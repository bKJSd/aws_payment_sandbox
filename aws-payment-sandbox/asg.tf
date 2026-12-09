# Amazon Linux 2023 최신 AMI
data "aws_ami" "al2023" {
  most_recent = true
  owners      = ["amazon"]

  filter {
    name   = "name"
    values = ["al2023-ami-2023.*-x86_64"]
  }

  filter {
    name   = "architecture"
    values = ["x86_64"]
  }
}

# 샌드박스는 IAM 역할을 새로 만들 수 없어 미리 만들어진 LabInstanceProfile을 사용합니다.
# (IAM 조회 권한이 없을 수 있어 이름을 직접 지정)
locals {
  lab_instance_profile = "LabInstanceProfile"
}

resource "aws_launch_template" "app" {
  name_prefix   = "${var.project}-lt-"
  image_id      = data.aws_ami.al2023.id
  instance_type = var.instance_type

  vpc_security_group_ids = [aws_security_group.app.id]

  iam_instance_profile {
    name = local.lab_instance_profile
  }

  # IMDSv2 강제 (메타데이터 탈취 방지)
  metadata_options {
    http_endpoint               = "enabled"
    http_tokens                 = "required"
    http_put_response_hop_limit = 1
  }

  # 1분 단위 지표 → Auto Scaling 반응이 빨라짐
  monitoring {
    enabled = true
  }

  # 샌드박스는 gp2, 35GB 이하만 허용
  block_device_mappings {
    device_name = "/dev/xvda"

    ebs {
      volume_size           = 10
      volume_type           = "gp2"
      encrypted             = var.enable_encryption
      delete_on_termination = true
    }
  }

  user_data = base64encode(templatefile("${path.module}/app/user_data.sh.tftpl", {
    app_py         = file("${path.module}/app/app.py")
    migrate_py     = file("${path.module}/app/migrate.py")
    db_host        = aws_db_instance.payment.address
    db_port        = aws_db_instance.payment.port
    db_name        = var.db_name
    db_user        = var.db_username
    db_password    = random_password.db.result
    receipt_bucket = aws_s3_bucket.receipts.bucket
    region         = var.region
  }))

  tag_specifications {
    resource_type = "instance"
    tags          = { Name = "${var.project}-app" }
  }

  tag_specifications {
    resource_type = "volume"
    tags          = { Name = "${var.project}-app" }
  }
}

resource "aws_autoscaling_group" "app" {
  name                      = "${var.project}-asg"
  min_size                  = var.asg_min
  desired_capacity          = var.asg_min
  max_size                  = var.asg_max
  vpc_zone_identifier       = aws_subnet.app[*].id
  target_group_arns         = [aws_lb_target_group.app.arn]
  health_check_type         = "ELB"
  health_check_grace_period = 300
  default_instance_warmup   = 120

  launch_template {
    id      = aws_launch_template.app.id
    version = aws_launch_template.app.latest_version
  }

  # 코드 변경 시 서버를 절반씩 순차 교체 (무중단 배포)
  instance_refresh {
    strategy = "Rolling"
    preferences {
      min_healthy_percentage = 50
    }
  }

  # CloudWatch 대시보드에서 대수 변화를 보기 위한 그룹 지표
  enabled_metrics = [
    "GroupDesiredCapacity",
    "GroupInServiceInstances",
    "GroupPendingInstances",
    "GroupTerminatingInstances",
  ]

  tag {
    key                 = "Name"
    value               = "${var.project}-app"
    propagate_at_launch = true
  }

  # 서버가 부팅할 때 NAT 경로가 있어야 패키지를 설치할 수 있음
  depends_on = [
    aws_route.app_nat,
    aws_route_table_association.app,
  ]
}

# 목표 추적 정책: 평균 CPU가 70%를 넘으면 증설, 내려가면 축소
resource "aws_autoscaling_policy" "cpu_target" {
  name                   = "${var.project}-cpu-target-${var.cpu_target}"
  autoscaling_group_name = aws_autoscaling_group.app.name
  policy_type            = "TargetTrackingScaling"

  target_tracking_configuration {
    predefined_metric_specification {
      predefined_metric_type = "ASGAverageCPUUtilization"
    }
    target_value = var.cpu_target
  }
}
