#!/bin/bash
# 2단계: 기존 결제 DB 데이터 → RDS 이관 + 정합성 검증
#   RDS는 Private 서브넷에 있어 Lab IDE에서 직접 접속할 수 없습니다.
#   그래서 CSV를 S3에 올리고, 결제 서버 한 대에서 SSM Run Command로 적재·검증합니다.
set -euo pipefail
cd "$(dirname "$0")/.."

BUCKET=$(terraform output -raw receipt_bucket)
ASG=$(terraform output -raw asg_name)
CSV=/tmp/legacy_payments.csv

echo "== 1. 원본 데이터 추출(샘플 생성) =="
python3 scripts/gen_legacy_data.py --out "$CSV" --rows "${ROWS:-1000}"
echo

echo "== 2. S3 업로드 =="
aws s3 cp "$CSV" "s3://$BUCKET/migration/legacy_payments.csv"
echo

IID=$(aws autoscaling describe-auto-scaling-groups --auto-scaling-group-names "$ASG" \
  --query "AutoScalingGroups[0].Instances[?LifecycleState=='InService'].InstanceId | [0]" --output text)
echo "== 3. 결제 서버($IID)에서 RDS 적재 실행 =="

CMD_ID=$(aws ssm send-command \
  --instance-ids "$IID" \
  --document-name AWS-RunShellScript \
  --comment "legacy payment migration" \
  --parameters 'commands=["/opt/payapp/venv/bin/python /opt/payapp/migrate.py"]' \
  --query Command.CommandId --output text)

aws ssm wait command-executed --command-id "$CMD_ID" --instance-id "$IID" || true
echo
aws ssm get-command-invocation --command-id "$CMD_ID" --instance-id "$IID" \
  --query '[Status, StandardOutputContent, StandardErrorContent]' --output text
echo
echo "위 '원본 CSV'의 건수·합계·MD5와 RDS 결과가 같으면 정합성 검증 완료입니다."
