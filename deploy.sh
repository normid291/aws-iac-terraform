#!/usr/bin/env bash
# Plans and applies the stack. Generates a database password once, keeps it in
# a gitignored file, and never prints it. Safe to rerun: terraform reconciles.
set -euo pipefail

export AWS_RETRY_MODE=adaptive
export AWS_MAX_ATTEMPTS=10

cd "$(dirname "$0")"

PATH="$HOME/.local/bin:$PATH"
export PATH

TERRAFORM="${TERRAFORM:-terraform}"
REGION="${AWS_REGION:-eu-west-2}"
PASSWORD_FILE="db-password.txt"

GREEN='\033[0;32m'; BLUE='\033[0;34m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
say() { echo -e "\n${BLUE}==> $*${NC}"; }
ok()  { echo -e "${GREEN}  ok    $*${NC}"; }
warn(){ echo -e "${YELLOW}  note  $*${NC}"; }
bad() { echo -e "${RED}  FAIL  $*${NC}"; }

say "Checking prerequisites"
command -v "$TERRAFORM" >/dev/null 2>&1 || { bad "terraform is not installed"; exit 1; }
aws sts get-caller-identity --query Account --output text >/dev/null
ok "terraform and AWS credentials"

if [ ! -f backend.hcl ]; then
  bad "backend.hcl is missing"
  echo "     run ./bootstrap.sh once to create the state bucket and lock table"
  exit 1
fi

say "Database password"
if [ -f "$PASSWORD_FILE" ]; then
  ok "using the existing $PASSWORD_FILE"
else
  # 36 base64 characters, no shell metacharacters that would need quoting.
  umask 077
  openssl rand -base64 36 | tr -d '\n/+=' > "$PASSWORD_FILE"
  python3 -c "import os;os.chmod('$PASSWORD_FILE',0o600)"
  ok "generated $PASSWORD_FILE, mode 600, gitignored"
fi
warn "the password is passed through TF_VAR_db_password, not on the command line"
export TF_VAR_db_password
TF_VAR_db_password=$(cat "$PASSWORD_FILE")

say "Init and validate"
"$TERRAFORM" init -input=false -reconfigure -backend-config=backend.hcl -no-color >/dev/null
"$TERRAFORM" validate -no-color >/dev/null
ok "configuration is valid"

say "Plan"
"$TERRAFORM" plan -input=false -no-color -out=tfplan | sed -n '/^Plan:/,$p'

say "Apply"
"$TERRAFORM" apply -input=false -no-color tfplan | sed -n '/Apply complete/,$p'
ok "applied"

say "Outputs"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
WEB_URL=$("$TERRAFORM" output -raw web_url)
INSTANCE_ID=$("$TERRAFORM" output -raw web_instance_id)
VPC_ID=$("$TERRAFORM" output -raw vpc_id)
cat > deployment-info.txt <<EOF
account=$ACCOUNT_ID
region=$REGION
vpc_id=$VPC_ID
instance_id=$INSTANCE_ID
web_url=$WEB_URL
EOF
ok "web_url      $WEB_URL"
ok "instance_id  $INSTANCE_ID"
ok "vpc_id       $VPC_ID"

say "Smoke test"
# The instance installs httpd from user data, which takes a minute after the
# API call returns. Poll rather than assert once.
ATTEMPT=0
PAGE=""
while [ "$ATTEMPT" -lt 40 ]; do
  PAGE=$(curl -sS -m 5 "$WEB_URL" 2>/dev/null || true)
  if printf '%s' "$PAGE" | grep -q "Provisioned by Terraform"; then break; fi
  sleep 5
  ATTEMPT=$((ATTEMPT + 1))
done
if printf '%s' "$PAGE" | grep -q "Provisioned by Terraform"; then
  ok "the instance serves the page it was given in user data"
else
  bad "no page after $((ATTEMPT * 5))s"
  warn "user data may still be running: SSM is the way in, there is no SSH"
  echo "     aws ssm start-session --target $INSTANCE_ID --region $REGION"
  echo "     sudo cloud-init status --long"
fi

echo
echo "Done. Run ./verify.sh to read the whole stack back from AWS."
