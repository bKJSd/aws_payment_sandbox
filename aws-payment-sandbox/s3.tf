# 결제 영수증 보관 버킷
resource "random_id" "suffix" {
  byte_length = 4
}

resource "aws_s3_bucket" "receipts" {
  bucket        = "${var.project}-receipts-${random_id.suffix.hex}"
  force_destroy = true # 샌드박스용. 운영에서는 false + Object Lock 검토

  tags = { Name = "${var.project}-receipts" }
}

# 퍼블릭 접근 전면 차단
resource "aws_s3_bucket_public_access_block" "receipts" {
  bucket                  = aws_s3_bucket.receipts.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

# 저장 데이터 암호화 (SSE-S3). 샌드박스는 KMS 키 생성 불가 → 운영은 SSE-KMS 권장
resource "aws_s3_bucket_server_side_encryption_configuration" "receipts" {
  bucket = aws_s3_bucket.receipts.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
  }
}

# 실수로 덮어쓰거나 지워도 이전 버전 복구 가능
resource "aws_s3_bucket_versioning" "receipts" {
  bucket = aws_s3_bucket.receipts.id

  versioning_configuration {
    status = "Enabled"
  }
}

# 오래된 영수증은 저렴한 스토리지로 자동 이동
resource "aws_s3_bucket_lifecycle_configuration" "receipts" {
  bucket = aws_s3_bucket.receipts.id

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
  bucket = aws_s3_bucket.receipts.id

  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Sid       = "DenyInsecureTransport"
      Effect    = "Deny"
      Principal = "*"
      Action    = "s3:*"
      Resource = [
        aws_s3_bucket.receipts.arn,
        "${aws_s3_bucket.receipts.arn}/*",
      ]
      Condition = {
        Bool = { "aws:SecureTransport" = "false" }
      }
    }]
  })

  depends_on = [aws_s3_bucket_public_access_block.receipts]
}
