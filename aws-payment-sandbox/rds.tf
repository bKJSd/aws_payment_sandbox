# 2단계: 결제 DB (RDS MySQL)
# 샌드박스 제한: Multi-AZ 불가, burstable 소형 인스턴스, gp2, Enhanced Monitoring 불가

resource "random_password" "db" {
  length  = 24
  special = false
}

resource "aws_db_subnet_group" "db" {
  name       = "${var.project}-db-subnets"
  subnet_ids = aws_subnet.db[*].id

  tags = { Name = "${var.project}-db-subnets" }
}

resource "aws_db_parameter_group" "mysql" {
  name_prefix = "${var.project}-mysql84-"
  family      = "mysql8.4"
  description = "Payment DB - TLS required, utf8mb4"

  # 암호화되지 않은 DB 연결 거부 (전송 구간 암호화)
  parameter {
    name  = "require_secure_transport"
    value = "1"
  }

  parameter {
    name  = "character_set_server"
    value = "utf8mb4"
  }

  parameter {
    name  = "time_zone"
    value = "Asia/Seoul"
  }

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_db_instance" "payment" {
  identifier     = "${var.project}-db"
  engine         = "mysql"
  engine_version = "8.4"
  instance_class = var.db_instance_class

  allocated_storage = 20
  storage_type      = "gp2"
  storage_encrypted = var.enable_encryption

  db_name  = var.db_name
  username = var.db_username
  password = random_password.db.result

  db_subnet_group_name   = aws_db_subnet_group.db.name
  vpc_security_group_ids = [aws_security_group.db.id]
  parameter_group_name   = aws_db_parameter_group.mysql.name
  publicly_accessible    = false

  multi_az                     = false # 샌드박스 미지원 (운영: true)
  backup_retention_period      = 0     # 생성 시간 단축용 (운영: 7~35일)
  monitoring_interval          = 0     # Enhanced Monitoring 미지원
  performance_insights_enabled = false

  apply_immediately   = true
  skip_final_snapshot = true
  deletion_protection = false

  tags = { Name = "${var.project}-db" }
}
