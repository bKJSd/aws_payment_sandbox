"""간단한 결제 API (데모용)

GET  /                 서비스 정보 + 응답한 서버 ID (로드밸런싱 확인용)
GET  /health           ALB 헬스체크
POST /payments         결제 승인 → RDS 저장 + S3 영수증 저장
GET  /payments         최근 결제 목록
GET  /payments/<id>    결제 단건 조회
GET  /stats            결제 건수/합계
GET  /burn?seconds=20  CPU 부하 발생 (Auto Scaling 데모용)
"""
import json
import os
import threading
import time
import urllib.request
import uuid
from datetime import datetime, timezone
from decimal import Decimal, InvalidOperation

import boto3
import pymysql
from flask import Flask, jsonify, request

app = Flask(__name__)

REGION = os.environ.get("AWS_REGION", "us-east-1")
BUCKET = os.environ["RECEIPT_BUCKET"]
S3 = boto3.client("s3", region_name=REGION)
RDS_CA = "/opt/payapp/rds-ca.pem"


def _instance_id():
    """IMDSv2로 자기 인스턴스 ID 조회"""
    try:
        token_req = urllib.request.Request(
            "http://169.254.169.254/latest/api/token",
            method="PUT",
            headers={"X-aws-ec2-metadata-token-ttl-seconds": "60"},
        )
        token = urllib.request.urlopen(token_req, timeout=1).read().decode()
        id_req = urllib.request.Request(
            "http://169.254.169.254/latest/meta-data/instance-id",
            headers={"X-aws-ec2-metadata-token": token},
        )
        return urllib.request.urlopen(id_req, timeout=1).read().decode()
    except Exception:
        return "unknown"


INSTANCE_ID = _instance_id()


def db():
    return pymysql.connect(
        host=os.environ["DB_HOST"],
        port=int(os.environ.get("DB_PORT", "3306")),
        user=os.environ["DB_USER"],
        password=os.environ["DB_PASSWORD"],
        database=os.environ["DB_NAME"],
        ssl={"ca": RDS_CA},
        cursorclass=pymysql.cursors.DictCursor,
        autocommit=True,
        connect_timeout=5,
        charset="utf8mb4",
    )


SCHEMA = """
CREATE TABLE IF NOT EXISTS payments (
    id          CHAR(36)      NOT NULL PRIMARY KEY,
    order_id    VARCHAR(64)   NOT NULL,
    amount      DECIMAL(12,2) NOT NULL,
    currency    CHAR(3)       NOT NULL DEFAULT 'KRW',
    status      VARCHAR(16)   NOT NULL,
    receipt_key VARCHAR(255)  NULL,
    served_by   VARCHAR(32)   NULL,
    created_at  DATETIME(3)   NOT NULL DEFAULT CURRENT_TIMESTAMP(3),
    UNIQUE KEY uk_order_id (order_id)
)
"""

_schema_lock = threading.Lock()
_schema_ready = False


def ensure_schema():
    global _schema_ready
    if _schema_ready:
        return
    with _schema_lock:
        if _schema_ready:
            return
        with db() as conn, conn.cursor() as cur:
            cur.execute(SCHEMA)
        _schema_ready = True


def to_json(row):
    out = {}
    for k, v in row.items():
        if isinstance(v, Decimal):
            out[k] = str(v)
        elif isinstance(v, datetime):
            out[k] = v.isoformat()
        else:
            out[k] = v
    return out


@app.get("/")
def index():
    return jsonify(service="payment-api", instance=INSTANCE_ID)


@app.get("/health")
def health():
    return jsonify(status="ok", instance=INSTANCE_ID)


@app.post("/payments")
def create_payment():
    body = request.get_json(silent=True) or {}
    order_id = str(body.get("order_id") or "").strip()
    currency = str(body.get("currency") or "KRW").upper()[:3]
    try:
        amount = Decimal(str(body.get("amount")))
    except (InvalidOperation, TypeError):
        return jsonify(error="amount must be a number"), 400

    if not order_id or len(order_id) > 64:
        return jsonify(error="order_id is required (max 64 chars)"), 400
    if amount <= 0 or amount > Decimal("100000000"):
        return jsonify(error="amount out of range"), 400

    ensure_schema()
    payment_id = str(uuid.uuid4())
    now = datetime.now(timezone.utc)

    # 1) DB에 승인 기록 (order_id 중복이면 거부 → 중복 결제 방지)
    try:
        with db() as conn, conn.cursor() as cur:
            cur.execute(
                "INSERT INTO payments (id, order_id, amount, currency, status, served_by) "
                "VALUES (%s, %s, %s, %s, 'APPROVED', %s)",
                (payment_id, order_id, amount, currency, INSTANCE_ID),
            )
    except pymysql.err.IntegrityError:
        return jsonify(error="duplicate order_id", order_id=order_id), 409

    # 2) S3에 영수증 저장 (서버 측 암호화)
    receipt_key = f"receipts/{now:%Y/%m/%d}/{payment_id}.json"
    receipt = {
        "payment_id": payment_id,
        "order_id": order_id,
        "amount": str(amount),
        "currency": currency,
        "status": "APPROVED",
        "approved_at": now.isoformat(),
        "served_by": INSTANCE_ID,
    }
    S3.put_object(
        Bucket=BUCKET,
        Key=receipt_key,
        Body=json.dumps(receipt, ensure_ascii=False).encode("utf-8"),
        ContentType="application/json",
        ServerSideEncryption="AES256",
    )

    with db() as conn, conn.cursor() as cur:
        cur.execute("UPDATE payments SET receipt_key=%s WHERE id=%s", (receipt_key, payment_id))

    return jsonify(receipt | {"receipt_key": receipt_key}), 201


@app.get("/payments")
def list_payments():
    ensure_schema()
    limit = min(max(request.args.get("limit", default=20, type=int), 1), 100)
    with db() as conn, conn.cursor() as cur:
        cur.execute("SELECT * FROM payments ORDER BY created_at DESC LIMIT %s", (limit,))
        rows = cur.fetchall()
    return jsonify(items=[to_json(r) for r in rows], served_by=INSTANCE_ID)


@app.get("/payments/<payment_id>")
def get_payment(payment_id):
    ensure_schema()
    with db() as conn, conn.cursor() as cur:
        cur.execute("SELECT * FROM payments WHERE id=%s", (payment_id,))
        row = cur.fetchone()
    if not row:
        return jsonify(error="not found"), 404
    return jsonify(to_json(row))


@app.get("/stats")
def stats():
    ensure_schema()
    with db() as conn, conn.cursor() as cur:
        cur.execute("SELECT COUNT(*) AS count, COALESCE(SUM(amount), 0) AS total FROM payments")
        row = cur.fetchone()
    return jsonify(to_json(row) | {"served_by": INSTANCE_ID})


@app.get("/burn")
def burn():
    """Auto Scaling 시연용 CPU 부하 (최대 25초)"""
    seconds = min(max(request.args.get("seconds", default=20, type=int), 1), 25)
    end = time.time() + seconds
    x = 0
    while time.time() < end:
        x += 1
    return jsonify(burned_seconds=seconds, instance=INSTANCE_ID)
