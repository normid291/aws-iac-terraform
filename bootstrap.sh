#!/usr/bin/env bash
# Creates the S3 bucket and DynamoDB table that hold Terraform state, then
# writes backend.hcl so the root module can use them. Safe to run twice.
set -euo pipefail

export AWS_RETRY_MODE=adaptive
export AWS_MAX_ATTEMPTS=10

cd "$(dirname "$0")"

PATH="$HOME/.local/bin:$PATH"
export PATH

TERRAFORM="${TERRAFORM:-terraform}"
REGION="${AWS_REGION:-eu-west-2}"

GREEN='\033[0;32m'; BLUE='\033[0;34m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
say() { echo -e "\n${BLUE}==> $*${NC}"; }
ok()  { echo -e "${GREEN}  ok    $*${NC}"; }
warn(){ echo -e "${YELLOW}  note  $*${NC}"; }
bad() { echo -e "${RED}  FAIL  $*${NC}"; }

say "Checking prerequisites"
if ! command -v "$TERRAFORM" >/dev/null 2>&1; then
  bad "terraform is not installed"
  echo "     install 1.6 or later, or set TERRAFORM=/path/to/terraform"
  exit 1
fi
ok "$("$TERRAFORM" version | head -1)"
ACCOUNT_ID=$(aws sts get-caller-identity --query Account --output text)
ok "account $ACCOUNT_ID, region $REGION"

# The backend has to exist before the root module can be initialised, so its
# own state stays local. That is the one unavoidable chicken and egg in this
# layout, and it is why bootstrap/ is a separate, tiny root module.
say "State backend"
if [ ! -f bootstrap/terraform.tfstate ]; then
  warn "bootstrap state is local, not remote, it cannot live in a bucket that does not exist yet"
fi
"$TERRAFORM" -chdir=bootstrap init -input=false -no-color >/dev/null
"$TERRAFORM" -chdir=bootstrap apply -input=false -auto-approve -no-color \
  -var "region=$REGION" | sed -n '/Apply complete/,$p'
ok "bucket and lock table applied"

BUCKET=$("$TERRAFORM" -chdir=bootstrap output -raw bucket)
TABLE=$("$TERRAFORM" -chdir=bootstrap output -raw dynamodb_table)

cat > backend.hcl <<EOF
bucket         = "$BUCKET"
key            = "infrastructure/terraform.tfstate"
region         = "$REGION"
encrypt        = true
dynamodb_table = "$TABLE"
EOF
ok "wrote backend.hcl for $BUCKET"

say "Root module"
"$TERRAFORM" init -input=false -reconfigure -backend-config=backend.hcl -no-color >/dev/null
ok "initialised against remote state"

echo
echo "Account:   $ACCOUNT_ID"
echo "Region:    $REGION"
echo "Bucket:    $BUCKET"
echo "Lock table: $TABLE"
echo
echo "Next: ./deploy.sh"
