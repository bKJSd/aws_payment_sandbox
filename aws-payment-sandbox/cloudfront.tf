# Cloudflare/Akamai 대체안
#  - 사용자 ↔ CloudFront 구간 HTTPS (CloudFront 기본 인증서, 도메인 불필요)
#  - AWS Shield Standard(DDoS 기본 방어)가 CloudFront 엣지에 자동 적용
#  - ALB는 CloudFront 엣지 IP에서 오는 요청만 받음(security.tf)
# 제한: 샌드박스에 도메인·ACM이 없어 CloudFront → ALB 구간은 HTTP입니다.
#       운영에서는 도메인 + ACM 인증서로 ALB에도 HTTPS를 적용합니다.

data "aws_cloudfront_cache_policy" "disabled" {
  name = "Managed-CachingDisabled"
}

data "aws_cloudfront_origin_request_policy" "all_viewer" {
  name = "Managed-AllViewer"
}

resource "aws_cloudfront_distribution" "app" {
  count   = var.enable_cloudfront ? 1 : 0
  enabled = true
  comment = "${var.project} payment API"

  origin {
    domain_name = aws_lb.app.dns_name
    origin_id   = "alb"

    custom_origin_config {
      http_port              = 80
      https_port             = 443
      origin_protocol_policy = "http-only"
      origin_ssl_protocols   = ["TLSv1.2"]
      origin_read_timeout    = 30
    }
  }

  default_cache_behavior {
    target_origin_id       = "alb"
    viewer_protocol_policy = "redirect-to-https"
    allowed_methods        = ["GET", "HEAD", "OPTIONS", "PUT", "POST", "PATCH", "DELETE"]
    cached_methods         = ["GET", "HEAD"]
    compress               = true

    # 결제 API는 캐시하면 안 되므로 캐싱 비활성화
    cache_policy_id          = data.aws_cloudfront_cache_policy.disabled.id
    origin_request_policy_id = data.aws_cloudfront_origin_request_policy.all_viewer.id
  }

  restrictions {
    geo_restriction {
      restriction_type = "none"
    }
  }

  viewer_certificate {
    cloudfront_default_certificate = true
  }

  tags = { Name = "${var.project}-cdn" }
}
