#!/bin/bash
# Auto Scaling 시연용 부하 발생
#   사용법: ./scripts/loadtest.sh [분(기본 10)] [동시 요청 수(기본 16)]
# 실행 중 다른 터미널에서 ./scripts/watch-scaling.sh 로 대수 변화를 확인하세요.
set -euo pipefail
cd "$(dirname "$0")/.."

MINUTES="${1:-10}"
CONCURRENCY="${2:-16}"
URL=$(terraform output -raw app_url)
END=$(( $(date +%s) + MINUTES * 60 ))

echo "대상: $URL/burn  |  ${MINUTES}분  |  동시 ${CONCURRENCY}개"
echo "중지하려면 Ctrl+C"

worker() {
  while [ "$(date +%s)" -lt "$END" ]; do
    curl -s -o /dev/null -m 40 "$URL/burn?seconds=20" || true
  done
}

for _ in $(seq 1 "$CONCURRENCY"); do
  worker &
done
trap 'kill $(jobs -p) 2>/dev/null; echo; echo "부하 중지"' INT TERM
wait
echo "부하 테스트 종료"
