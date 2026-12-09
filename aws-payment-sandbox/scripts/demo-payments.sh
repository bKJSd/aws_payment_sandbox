#!/bin/bash
# 결제 API 동작 확인: 결제 5건 생성 → 목록/통계 조회 → 로드밸런싱 확인
set -euo pipefail
cd "$(dirname "$0")/.."

URL=$(terraform output -raw app_url)
echo "접속 주소: $URL"
echo

echo "== 1. 응답 서버 확인 (요청마다 다른 인스턴스가 응답하면 로드밸런싱 OK) =="
for i in 1 2 3 4 5 6; do
  curl -s "$URL/"; echo
done
echo

echo "== 2. 결제 5건 생성 =="
for i in 1 2 3 4 5; do
  ORDER="ORD-$(date +%s)-$i"
  curl -s -X POST "$URL/payments" \
    -H 'Content-Type: application/json' \
    -d "{\"order_id\":\"$ORDER\",\"amount\":$((i * 10000)),\"currency\":\"KRW\"}"
  echo
done
echo

echo "== 3. 같은 주문번호로 다시 결제 → 409 (중복 결제 방지) =="
curl -s -o /dev/null -w "HTTP %{http_code}\n" -X POST "$URL/payments" \
  -H 'Content-Type: application/json' \
  -d "{\"order_id\":\"$ORDER\",\"amount\":10000}"
echo

echo "== 4. 통계 =="
curl -s "$URL/stats"; echo
echo

echo "== 5. S3에 저장된 영수증 =="
aws s3 ls "s3://$(terraform output -raw receipt_bucket)/receipts/" --recursive | tail -5
