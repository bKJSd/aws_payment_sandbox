"""기존 결제 시스템에서 추출했다고 가정한 샘플 데이터(CSV) 생성 + 원본 체크섬 출력

같은 시드를 쓰므로 언제 실행해도 같은 데이터가 나옵니다.
"""
import argparse
import csv
import hashlib
import random
from datetime import datetime, timedelta
from decimal import Decimal


def main():
    p = argparse.ArgumentParser()
    p.add_argument("--out", default="legacy_payments.csv")
    p.add_argument("--rows", type=int, default=1000)
    args = p.parse_args()

    rnd = random.Random(42)
    base = datetime(2026, 1, 1, 0, 0, 0)
    rows = []
    for i in range(1, args.rows + 1):
        rows.append({
            "id": i,
            "order_id": f"LEGACY-{i:06d}",
            "amount": f"{Decimal(rnd.randrange(10, 5000) * 100):.2f}",
            "status": rnd.choice(["APPROVED", "APPROVED", "APPROVED", "CANCELLED", "REFUNDED"]),
            "created_at": (base + timedelta(seconds=rnd.randrange(0, 300 * 24 * 3600))).strftime("%Y-%m-%d %H:%M:%S"),
        })

    with open(args.out, "w", newline="", encoding="utf-8") as f:
        w = csv.DictWriter(f, fieldnames=["id", "order_id", "amount", "status", "created_at"])
        w.writeheader()
        w.writerows(rows)

    lines = [f"{r['id']}|{r['order_id']}|{Decimal(r['amount']):.2f}|{r['status']}|{r['created_at']}" for r in rows]
    total = sum(Decimal(r["amount"]) for r in rows)
    print(f"원본 CSV 생성: {args.out}")
    print(f"  건수: {len(rows)}")
    print(f"  합계: {total:.2f}")
    print(f"  MD5 : {hashlib.md5(chr(10).join(lines).encode('utf-8')).hexdigest()}")


if __name__ == "__main__":
    main()
