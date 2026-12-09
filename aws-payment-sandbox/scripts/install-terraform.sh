#!/bin/bash
# Lab IDE 터미널에 Terraform 설치 (세션마다 환경이 초기화되므로 매번 실행)
set -euo pipefail

TF_VERSION="${TF_VERSION:-1.9.8}"

if command -v terraform >/dev/null 2>&1; then
  terraform version
  exit 0
fi

case "$(uname -m)" in
  x86_64)  ARCH=amd64 ;;
  aarch64) ARCH=arm64 ;;
  *) echo "지원하지 않는 CPU: $(uname -m)"; exit 1 ;;
esac

mkdir -p "$HOME/bin"
TMP=$(mktemp -d)
curl -fsSL -o "$TMP/tf.zip" "https://releases.hashicorp.com/terraform/${TF_VERSION}/terraform_${TF_VERSION}_linux_${ARCH}.zip"
python3 -m zipfile -e "$TMP/tf.zip" "$HOME/bin"
chmod +x "$HOME/bin/terraform"
rm -rf "$TMP"

if ! grep -q 'HOME/bin' "$HOME/.bashrc" 2>/dev/null; then
  echo 'export PATH="$HOME/bin:$PATH"' >> "$HOME/.bashrc"
fi
export PATH="$HOME/bin:$PATH"
terraform version
echo
echo "설치 완료. 새 터미널이 아니라면 다음을 한 번 실행하세요:  export PATH=\"\$HOME/bin:\$PATH\""
