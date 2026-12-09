# AWS 결제 서비스 인프라 — AWS Academy 샌드박스 구현

트래픽 변동이 큰 결제 서비스를 **VPC 격리 + ALB + Auto Scaling + RDS + S3 + CloudWatch**로 구성합니다.
샌드박스는 세션이 끝나면 모든 리소스가 삭제되므로, Terraform으로 매 세션 **15분 안에 다시 생성**하는 방식입니다.

```
사용자 ──HTTPS──▶ CloudFront (Shield Standard)
                     │ HTTP (CloudFront IP만 허용)
                     ▼
              ALB (Public Subnet × 2 AZ)
                     │ :8080
                     ▼
     EC2 Auto Scaling 2~6대 (Private App Subnet × 2 AZ)
          │ :3306 TLS                   │ S3 Gateway Endpoint
          ▼                             ▼
   RDS MySQL (Private DB Subnet)    S3 영수증 버킷 (암호화·버전관리)

   CloudWatch 대시보드·알람 ──▶ SNS 이메일
```

## 파일 구성

| 파일 | 내용 |
|---|---|
| `network.tf` | VPC, Public/App/DB 서브넷(2 AZ), NAT, S3 엔드포인트 |
| `security.tf` | 보안그룹 (CloudFront→ALB→EC2→RDS 경로만 허용) |
| `alb.tf` | ALB, 대상 그룹, 헬스체크 |
| `asg.tf` | 시작 템플릿, Auto Scaling 그룹, CPU 70% 목표 추적 정책 |
| `rds.tf` | RDS MySQL 8.4 (TLS 강제) |
| `s3.tf` | 영수증 버킷 (퍼블릭 차단, 암호화, 버전관리, 수명주기, HTTPS 강제) |
| `cloudfront.tf` | HTTPS 제공 + DDoS 기본 방어 |
| `monitoring.tf` | CloudWatch 알람 4종, 대시보드, SNS |
| `app/` | 결제 API(Flask), 부팅 스크립트, DB 이관 스크립트 |
| `scripts/` | Terraform 설치, 동작 확인, 부하 테스트, DB 이관 |

---

## 매 세션 실행 순서

### 0. 세션 시작
1. AWS Academy 샌드박스에서 **Start Lab** → `Lab status: ready` 확인
2. **Details → Show** → `LabIDEURL`을 새 탭으로 열기 (VS Code)
3. 메뉴 **Terminal → New Terminal**

### 1. 코드 가져오기
GitHub에 올려두었다면:
```bash
git clone https://github.com/<내계정>/aws-payment-sandbox.git
cd aws-payment-sandbox
```
GitHub이 없으면 VS Code 왼쪽 탐색기에 zip을 끌어다 놓고 `unzip aws-payment-sandbox.zip && cd aws-payment-sandbox`.

### 2. Terraform 설치
```bash
bash scripts/install-terraform.sh
export PATH="$HOME/bin:$PATH"
```

### 3. 인프라 생성 (약 10~15분, RDS가 가장 오래 걸림)
```bash
terraform init
terraform apply                                   # yes 입력
# 알람 메일을 받으려면:
# terraform apply -var="alert_email=내메일@example.com"
```
끝나면 `app_url`, `dashboard_url` 등이 출력됩니다.
서버 부팅·패키지 설치에 3~5분이 더 걸리니, 바로 접속이 안 되면 잠시 기다리세요.

### 4. 동작 확인
```bash
./scripts/demo-payments.sh
```
- 요청마다 `instance` 값이 바뀌면 → **ALB 로드밸런싱 확인**
- 결제 생성 201, 같은 주문번호 재결제 409 → **중복 결제 방지**
- S3 목록에 영수증 JSON → **영수증 보관 확인**

### 5. DB 이관 + 정합성 검증 (계획서 2단계)
```bash
./scripts/migrate-db.sh
```
원본 CSV와 RDS의 **건수·합계·MD5**가 같으면 `일치 ✅`가 출력됩니다.

### 6. Auto Scaling 시연 (발표 하이라이트)
터미널을 두 개 엽니다.
```bash
# 터미널 A
./scripts/watch-scaling.sh
# 터미널 B
./scripts/loadtest.sh 12 16      # 12분 동안 동시 16개 요청
```
- 3~5분 뒤 CPU가 70%를 넘으면 Desired가 2 → 3, 4… 로 증가합니다
- CloudWatch 대시보드에서 CPU 그래프와 서버 대수 그래프를 **캡처**하세요
- 부하를 멈추면 약 15분 뒤 다시 2대로 줄어듭니다 (Scale-in은 보수적으로 동작)

### 7. 세션 종료 전
- 발표용 스크린샷: 대시보드, ASG 활동 기록, EC2 목록, ALB 대상 그룹, S3 영수증, RDS 정보, 보안그룹 규칙
- 세션이 끝나면 자동으로 삭제되지만, 일찍 끝낼 때는 `terraform destroy`

---

## 계획서 대비 구현 범위

| 계획 | 샌드박스 구현 | 비고 |
|---|---|---|
| EC2 기본 2대, 최대 10대 | 기본 2대, **최대 6대** | EC2 동시 실행 9대 제한. 운영값은 `asg_max = 10` |
| CPU 70% 초과 시 증설 | ✅ 목표 추적 정책 70% | |
| ALB 트래픽 분산 | ✅ 2 AZ | |
| RDS 결제 DB | ✅ MySQL 8.4, TLS 강제 | Multi-AZ는 샌드박스 미지원 |
| S3 영수증 보관 | ✅ 암호화·버전관리·수명주기·HTTPS 강제 | |
| HTTPS + ACM | △ CloudFront 기본 인증서로 HTTPS | 도메인·ACM 없음. 운영은 도메인 + ACM |
| Cloudflare/Akamai DDoS·WAF | △ CloudFront + Shield Standard | 외부 서비스·WAF 사용 불가 → 운영에서 AWS WAF 적용 |
| VPC 격리, Private Subnet | ✅ App/DB 서브넷 분리, DB는 인터넷 경로 없음 | |
| IAM 최소 권한 | △ 미리 제공된 LabRole 사용 | 역할 생성 불가 → 최소 권한 정책은 설계 문서로 제시 |
| 2단계 DB 마이그레이션 | ✅ CSV → RDS 적재 + 건수·합계·MD5 검증 | 운영은 AWS DMS 검토 |
| 3단계 Terraform 배포 | ✅ 전체 코드화 | |
| 4단계 DNS 점진 전환 | ✗ | 도메인 등록 불가. 운영은 Route 53 가중치 라우팅 |
| 5단계 2주 모니터링 | ✗ | 세션 제한. 대시보드·알람으로 대체 시연 |
| CloudWatch 모니터링·알람 | ✅ 대시보드 + 알람 4종 + SNS | |
| Reserved Instance, Support 플랜 | ✗ | 문서로만 제시 |

## 샌드박스 때문에 타협한 보안 항목 (발표 시 "운영 전환 시 개선점"으로 제시)
1. **DB 비밀번호**: 부팅 스크립트로 전달 → 운영은 Secrets Manager + 자동 교체
2. **암호화 키**: AWS 관리형 키 → 운영은 고객 관리형 KMS 키
3. **CloudFront → ALB 구간 HTTP** → 운영은 도메인 + ACM으로 ALB HTTPS
4. **IAM**: 넓은 LabRole → 운영은 EC2 전용 역할(S3 영수증 버킷 PutObject, SSM 접근만 허용)
5. **단일 NAT, Single-AZ RDS** → 운영은 AZ별 NAT, Multi-AZ RDS

---

## 문제 해결

| 증상 | 확인/조치 |
|---|---|
| `terraform apply`에서 권한 오류 | 오류에 나온 서비스가 샌드박스 허용 목록에 있는지 확인 |
| 인스턴스가 계속 생성·종료됨 | `aws autoscaling describe-scaling-activities --auto-scaling-group-name paysvc-asg` 확인. EBS 암호화 문제면 `terraform apply -var="enable_encryption=false"` |
| RDS 생성 실패 (암호화 관련) | 위와 같이 `enable_encryption=false` |
| 접속 시 502/503 | 서버 부팅 중(3~5분 대기). 계속되면 EC2 콘솔 → 인스턴스 → 연결 → Session Manager → `sudo tail -50 /var/log/payapp-bootstrap.log` |
| CloudFront 오류 | `terraform apply -var="enable_cloudfront=false"` 로 ALB 직접 접속 |
| `migrate-db.sh`가 멈춤 | 서버가 SSM에 등록되기까지 몇 분 걸림. 잠시 후 재실행 |

## Git에 올릴 때
`.gitignore`가 상태 파일(`*.tfstate`)과 `.terraform/`을 제외합니다. 상태 파일에는 DB 비밀번호가 들어 있으니 절대 커밋하지 마세요.
