variable "region" {
  description = "샌드박스 허용 리전 (us-east-1 고정)"
  type        = string
  default     = "us-east-1"
}

variable "project" {
  description = "리소스 이름 접두어 (소문자, 숫자, 하이픈)"
  type        = string
  default     = "paysvc"
}

variable "vpc_cidr" {
  type    = string
  default = "10.20.0.0/16"
}

# ---------- EC2 / Auto Scaling ----------
variable "instance_type" {
  description = "샌드박스 허용: t2/t3 nano·micro·small"
  type        = string
  default     = "t3.micro"
}

variable "asg_min" {
  description = "평상시 기본 대수"
  type        = number
  default     = 2
}

variable "asg_max" {
  description = "샌드박스는 EC2 동시 실행 9대 제한(Lab IDE 포함 가능) → 6대로 제한. 운영 설계는 10대."
  type        = number
  default     = 6

  validation {
    condition     = var.asg_max <= 8
    error_message = "샌드박스 EC2 동시 실행 제한(9대) 때문에 asg_max는 8 이하로 두세요."
  }
}

variable "cpu_target" {
  description = "Auto Scaling 목표 평균 CPU(%)"
  type        = number
  default     = 70
}

# ---------- RDS ----------
variable "db_instance_class" {
  description = "샌드박스 허용: burstable nano·micro·small·medium"
  type        = string
  default     = "db.t3.micro"
}

variable "db_name" {
  type    = string
  default = "payment"
}

variable "db_username" {
  type    = string
  default = "payadmin"
}

# ---------- 보안 ----------
variable "enable_encryption" {
  description = "EBS·RDS 저장 데이터 암호화(AWS 관리형 키). 샌드박스에서 인스턴스/DB 생성이 실패하면 false로 바꿔 보세요."
  type        = bool
  default     = true
}

variable "enable_cloudfront" {
  description = "CloudFront로 HTTPS 제공 + ALB는 CloudFront에서 오는 요청만 허용"
  type        = bool
  default     = true
}

# ---------- 알림 ----------
variable "alert_email" {
  description = "CloudWatch 알람을 받을 이메일 (비워두면 구독 생략). 구독 확인 메일을 눌러야 수신됩니다."
  type        = string
  default     = ""
}
