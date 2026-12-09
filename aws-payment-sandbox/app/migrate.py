"""기존 결제 데이터(CSV) → RDS 이관 + 정합성 검증

결제 서버 안에서 SSM Run Command로 실행됩니다 (scripts/migrate-db.sh).
S3의 migration/legacy_payments.csv를 읽어 payments_legacy 테이블에 적재하고,
원본과 같은 방식으로 건수·합계·MD5 체크섬을 계산해 출력합니다.
"""
import csv
import hashlib
import io
import os
from decimal import Decimal

import boto3
import pymysql

ENV_FILE = "/etc/payapp.env"
CSV_KEY = "migration/legacy_payments.csv"
TABLE = "payments_legacy"


def load_env():
    with open(ENV_FILE, encoding="utf-8") as f:
        for line in f:
            line = line.strip()
            if line and not line.startswith("#") and "=" in line:
                k, v = line.split("=", 1)
                os.environ.setdefault(k, v)


def canonical(rows):
    """원본/이관본을 같은 형식으로 정렬·직렬화해 비교"""
    lines = [
        f"{int(r['id'])}|{r['order_id']}|{Decimal(str(r['amount'])):.2f}|{r['status']}|{r['created_at']}"
        for r in sorted(rows, key=lambda r: int(r["id"]))
    ]
    total = sum(Decimal(str(r["amount"])) for r in rows)
    md5 = hashlib.md5("\n".join(lines).encode("utf-8")).hexdigest()
    return len(rows), total, md5


def main():
    load_env()
    s3 = boto3.client("s3", region_name=os.environ["AWS_REGION"])
    body = s3.get_object(Bucket=os.environ["RECEIPT_BUCKET"], Key=CSV_KEY)["Body"].read().decode("utf-8")
    src_rows = list(csv.DictReader(io.StringIO(body)))

    conn = pymysql.connect(
        host=os.environ["DB_HOST"],
        port=int(os.environ["DB_PORT"]),
        user=os.environ["DB_USER"],
        password=os.environ["DB_PASSWORD"],
        database=os.environ["DB_NAME"],
        ssl={"ca": "/opt/payapp/rds-ca.pem"},
        cursorclass=pymysql.cursors.DictCursor,
        charset="utf8mb4",
    )
    with conn:
        with conn.cursor() as cur:
            cur.execute(
                f"""CREATE TABLE IF NOT EXISTS {TABLE} (
                    id         INT           NOT NULL PRIMARY KEY,
                    order_id   VARCHAR(64)   NOT NULL,
                    amount     DECIMAL(12,2) NOT NULL,
                    status     VARCHAR(16)   NOT NULL,
                    created_at DATETIME      NOT NULL
                )"""
            )
            cur.execute(f"TRUNCATE TABLE {TABLE}")
            cur.executemany(
                f"INSERT INTO {TABLE} (id, order_id, amount, status, created_at) VALUES (%s, %s, %s, %s, %s)",
                [(r["id"], r["order_id"], r["amount"], r["status"], r["created_at"]) for r in src_rows],
            )
        conn.commit()

        with conn.cursor() as cur:
            cur.execute(f"SELECT id, order_id, amount, status, created_at FROM {TABLE}")
            db_rows = cur.fetchall()

    for r in db_rows:
        r["created_at"] = r["created_at"].strftime("%Y-%m-%d %H:%M:%S")

    src = canonical(src_rows)
    dst = canonical(db_rows)

    print("=== 이관 정합성 검증 ===")
    print(f"{'항목':<8}{'원본(CSV)':<36}{'RDS':<36}")
    print(f"{'건수':<8}{src[0]:<36}{dst[0]:<36}")
    print(f"{'합계':<8}{str(src[1]):<36}{str(dst[1]):<36}")
    print(f"{'MD5':<8}{src[2]:<36}{dst[2]:<36}")
    print("결과:", "일치 ✅" if src == dst else "불일치 ❌")


if __name__ == "__main__":
    main()
