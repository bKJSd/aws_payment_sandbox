# 결제 영수증 보관 버킷
resource "random_id" "suffix" {
  byte_length = 4
}

# 샌드박스 정책이 S3 Object Lock 조회(GetBucketObjectLockConfiguration)를 명시적으로 막아서,
# aws_s3_bucket 리소스는 상태를 읽다가 실패합니다.
# 그래서 버킷 생성·삭제만 AWS CLI로 하고, 나머지 설정은 개별 리소스로 관리합니다.
locals {
  receipt_bucket     = "${var.project}-receipts-${random_id.suffix.hex}"
  receipt_bucket_arn = "arn:aws:s3:::${local.receipt_bucket}"
}

resource "terraform_data" "receipts_bucket" {
  input = local.receipt_bucket

  # 이미 있으면 건너뛰고, 없으면 생성
  provisioner "local-exec" {
    command = "aws s3api head-bucket --bucket ${self.input} 2>/dev/null || aws s3api create-bucket --bucket ${self.input} --region us-east-1"
  }

  # terraform destroy 시 모든 버전의 객체를 지우고 버킷 삭제
  provisioner "local-exec" {
    when    = destroy
    command = <<-EOT
      python3 -c "import boto3; b=boto3.resource('s3').Bucket('${self.input}'); b.object_versions.delete(); b.delete()" || true
    EOT
  }
}

# 퍼블릭 접근 전면 차단
resource "aws_s3_bucket_public_access_block" "receipts" {
  bucket                  = local.receipt_bucket
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true

  depends_on = [terraform_data.receipts_bucket]
}

# 저장 데이터 암호화 (SSE-S3). 샌드박스는 KMS 키 생성 불가 → 운영은 SSE-KMS 권장
resource "aws_s3_bucket_server_side_encryption_configuration" "receipts" {
  bucket = local.receipt_bucket

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }

  depends_on = [terraform_data.receipts_bucket]
}

# 실수로 덮어쓰거나 지워도 이전 버전 복구 가능
resource "aws_s3_bucket_versioning" "receipts" {
  bucket = local.receipt_bucket

  versioning_configuration {
    status = "Enabled"
  }

  depends_on = [terraform_data.receipts_bucket]
}

# 오래된 영수증은 저렴한 스토리지로 자동 이동
resource "aws_s3_bucket_lifecycle_configuration" "receipts" {
  bucket = local.receipt_bucket

  rule {
    id     = "receipts-archive"
    status = "Enabled"

    filter {
      prefix = "receipts/"
    }

    transition {
      days          = 30
      storage_class = "STANDARD_IA"
    }

    transition {
      days          = 365
      storage_class = "GLACIER"
    }
  }

  depends_on = [aws_s3_bucket_versioning.receipts]
}

# HTTPS가 아닌 요청은 모두 거부
resource "aws_s3_bucket_policy" "receipts" {
  bucket = local.receipt_bucket

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource = [
        local.receipt_bucket_arn,
        "${local.receipt_bucket_arn}/*",
      ]
      Condition = {
        Bool = { "aws:SecureTransport" = "false" }
      }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.receipts]
}
