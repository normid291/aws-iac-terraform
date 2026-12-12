#!/usr/bin/env bash
# Removes everything this project created, including the state bucket and lock
# table, then reads the account back and names anything that survived.
#
# `terraform destroy` alone is not enough. The database is created with
# deletion_protection = true, and Terraform cannot lower that as part of a
# destroy, so the destroy fails with InvalidParameterCombination and the
# database keeps billing. This script turns the protection off first.
set -euo pipefail

export AWS_RETRY_MODE=adaptive
export AWS_MAX_ATTEMPTS=10

cd "$(dirname "$0")"

# Terraform is often installed into a per user bin directory that a
# non-login shell does not pick up. Add it rather than make the reader do it.
PATH="$HOME/.local/bin:$PATH"
export PATH

TERRAFORM="${TERRAFORM:-terraform}"
REGION="${AWS_REGION:-eu-west-2}"
PROJECT="aws-iac-terraform"
PASSWORD_FILE="db-password.txt"

GREEN='\033[0;32m'; BLUE='\033[0;34m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
say() { echo -e "\n${BLUE}==> $*${NC}"; }
ok()  { echo -e "${GREEN}  ok    $*${NC}"; }
warn(){ echo -e "${YELLOW}  note  $*${NC}"; }
bad() { echo -e "${RED}  FAIL  $*${NC}"; }

ASSUME_YES=0
for arg in "$@"; do
  case "$arg" in
    --yes|-y) ASSUME_YES=1 ;;
    *) echo "unknown option: $arg"; exit 2 ;;
  esac
done

awsq() { aws "$@" --region "$REGION"; }

# Check this before asking for confirmation. A teardown that stops at the first
# terraform call after the user has typed the project name is worse than one
# that refuses immediately.
if ! command -v "$TERRAFORM" >/dev/null 2>&1; then
  bad "terraform is not installed or not on PATH"
  echo "     install 1.6 or later, or run with TERRAFORM=/path/to/terraform ./cleanup.sh"
  exit 1
fi
ok "$("$TERRAFORM" version | head -1)"

if [ "$ASSUME_YES" != "1" ]; then
  echo "This deletes the VPC, the web instance, the database, the state bucket"
  echo "and the lock table for $PROJECT in $REGION."
  read -r -p "Type $PROJECT to continue: " ANSWER
  if [ "$ANSWER" != "$PROJECT" ]; then
    echo "aborted"
    exit 1
  fi
fi

if [ -f backend.hcl ]; then
  "$TERRAFORM" init -input=false -reconfigure -backend-config=backend.hcl -no-color >/dev/null
fi

# Destroy needs the variable too, even though it is not used to create anything.
if [ -f "$PASSWORD_FILE" ]; then
  export TF_VAR_db_password
  TF_VAR_db_password=$(cat "$PASSWORD_FILE")
else
  warn "no $PASSWORD_FILE, passing a placeholder, the value is not read on destroy"
  export TF_VAR_db_password="placeholder-for-destroy-only"
fi

say "Lowering database deletion protection"
DB_ID=$(awsq rds describe-db-instances \
  --query "DBInstances[?DBInstanceIdentifier=='${PROJECT}-db'].DBInstanceIdentifier" --output text 2>/dev/null || true)
if [ -n "$DB_ID" ]; then
  PROTECTED=$(awsq rds describe-db-instances --db-instance-identifier "$DB_ID" \
    --query 'DBInstances[0].DeletionProtection' --output text)
  if [ "$PROTECTED" = "True" ]; then
    "$TERRAFORM" apply -input=false -auto-approve -no-color \
      -var 'db_deletion_protection=false' \
      -target=module.rds | sed -n '/Apply complete/,$p'
    ok "deletion protection is off"
  else
    ok "already off"
  fi
else
  ok "no database to protect"
fi

say "Destroying the stack"
"$TERRAFORM" destroy -input=false -auto-approve -no-color \
  -var 'db_deletion_protection=false' | sed -n '/Destroy complete/,$p'
ok "stack destroyed"

say "Destroying the state backend"
# force_destroy on the bucket means the state objects go with it.
"$TERRAFORM" -chdir=bootstrap destroy -input=false -auto-approve -no-color \
  -var "region=$REGION" | sed -n '/Destroy complete/,$p'
ok "bucket and lock table destroyed"

say "Reading the account back"
LEFT=0
VPC_COUNT=$(awsq ec2 describe-vpcs --filters "Name=tag:Name,Values=${PROJECT}-vpc" \
  --query 'length(Vpcs)' --output text)
if [ "$VPC_COUNT" = "0" ]; then ok "no VPC"; else bad "$VPC_COUNT VPCs still exist"; LEFT=1; fi

INSTANCE_COUNT=$(awsq ec2 describe-instances \
  --filters "Name=tag:Name,Values=${PROJECT}-web" "Name=instance-state-name,Values=pending,running,stopping,stopped" \
  --query 'length(Reservations[].Instances[])' --output text)
if [ "$INSTANCE_COUNT" = "0" ]; then ok "no instance"; else bad "$INSTANCE_COUNT instances still exist"; LEFT=1; fi

DB_COUNT=$(awsq rds describe-db-instances \
  --query "length(DBInstances[?DBInstanceIdentifier=='${PROJECT}-db'])" --output text)
if [ "$DB_COUNT" = "0" ]; then ok "no database"; else bad "$DB_COUNT databases still exist"; LEFT=1; fi

SG_COUNT=$(awsq ec2 describe-security-groups \
  --filters "Name=group-name,Values=${PROJECT}-web-sg,${PROJECT}-db-sg" \
  --query 'length(SecurityGroups)' --output text)
if [ "$SG_COUNT" = "0" ]; then ok "no security groups"; else bad "$SG_COUNT security groups still exist"; LEFT=1; fi

BUCKET=$(grep -oE '"[^"]*state-[0-9]+"' backend.hcl 2>/dev/null | tr -d '"' || true)
if [ -n "$BUCKET" ]; then
  if awsq s3api head-bucket --bucket "$BUCKET" >/dev/null 2>&1; then
    bad "state bucket $BUCKET still exists"
    LEFT=1
  else
    ok "state bucket gone"
  fi
fi

if awsq dynamodb describe-table --table-name "${PROJECT}-state-lock" >/dev/null 2>&1; then
  bad "lock table still exists"
  LEFT=1
else
  ok "lock table gone"
fi

if aws iam get-role --role-name "${PROJECT}-ec2-role" >/dev/null 2>&1; then
  bad "role ${PROJECT}-ec2-role still exists"
  LEFT=1
else
  ok "instance role gone"
fi
if aws iam get-instance-profile --instance-profile-name "${PROJECT}-ec2-profile" >/dev/null 2>&1; then
  bad "instance profile ${PROJECT}-ec2-profile still exists"
  LEFT=1
else
  ok "instance profile gone"
fi

echo
if [ "$LEFT" = "0" ]; then
  echo -e "${GREEN}Teardown complete, nothing from this project remains${NC}"
else
  echo -e "${RED}Something survived, see the FAIL lines above${NC}"
  exit 1
fi
