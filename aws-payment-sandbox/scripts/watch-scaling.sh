#!/bin/bash
# 30초마다 Auto Scaling 대수와 인스턴스 상태 출력
set -euo pipefail
cd "$(dirname "$0")/.."

ASG=$(terraform output -raw asg_name)

while true; do
  echo "===== $(date '+%H:%M:%S') ====="
  aws autoscaling describe-auto-scaling-groups \
    --auto-scaling-group-names "$ASG" \
    --query 'AutoScalingGroups[0].{Desired:DesiredCapacity,Min:MinSize,Max:MaxSize,Instances:Instances[].[InstanceId,LifecycleState,HealthStatus]}' \
    --output table
  aws autoscaling describe-scaling-activities \
    --auto-scaling-group-name "$ASG" --max-items 3 \
    --query 'Activities[].[StartTime,StatusCode,Description]' --output text
  sleep 30
done
