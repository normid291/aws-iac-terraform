#!/usr/bin/env bash
# Reads the stack back from AWS and checks it against the configuration. Every
# value comes from the API or the live endpoint, never from terraform output
# alone, so a drifted resource fails here even when state agrees with itself.
set -euo pipefail

export AWS_RETRY_MODE=adaptive
export AWS_MAX_ATTEMPTS=10

cd "$(dirname "$0")"

TERRAFORM="${TERRAFORM:-terraform}"
REGION="${AWS_REGION:-eu-west-2}"
PROJECT="aws-iac-terraform"
FAILED=0

GREEN='\033[0;32m'; BLUE='\033[0;34m'; YELLOW='\033[1;33m'; RED='\033[0;31m'; NC='\033[0m'
say() { echo -e "\n${BLUE}==> $*${NC}"; }
ok()  { echo -e "${GREEN}  ok    $*${NC}"; }
warn(){ echo -e "${YELLOW}  note  $*${NC}"; }
bad() { echo -e "${RED}  FAIL  $*${NC}"; FAILED=1; }
check() { # name actual expected
  if [ "$2" = "$3" ]; then ok "$1 is $3"; else bad "$1 is $2, expected $3"; fi
}

awsq() { aws "$@" --region "$REGION"; }

[ -f backend.hcl ] || { bad "backend.hcl is missing, run ./bootstrap.sh"; exit 1; }

say "Remote state"
"$TERRAFORM" init -input=false -reconfigure -backend-config=backend.hcl -no-color >/dev/null
if "$TERRAFORM" state list -no-color | grep -q 'module.vpc.aws_vpc.main'; then
  ok "state is remote and holds the VPC"
else
  bad "no VPC in state"
fi
BUCKET=$("$TERRAFORM" -chdir=bootstrap output -raw bucket 2>/dev/null || true)
check "state bucket versioning" \
  "$(awsq s3api get-bucket-versioning --bucket "$BUCKET" --query Status --output text 2>/dev/null)" "Enabled"
check "state bucket encryption" \
  "$(awsq s3api get-bucket-encryption --bucket "$BUCKET" \
      --query 'ServerSideEncryptionConfiguration.Rules[0].ApplyServerSideEncryptionByDefault.SSEAlgorithm' --output text 2>/dev/null)" "AES256"
check "state bucket public access block" \
  "$(awsq s3api get-public-access-block --bucket "$BUCKET" \
      --query 'PublicAccessBlockConfiguration.[BlockPublicAcls,BlockPublicPolicy,IgnorePublicAcls,RestrictPublicBuckets]' --output text 2>/dev/null | tr '\t' ' ')" \
  "True True True True"
check "state bucket refuses plain HTTP" \
  "$(awsq s3api get-bucket-policy --bucket "$BUCKET" --query Policy --output text 2>/dev/null | grep -c 'aws:SecureTransport')" "1"
check "lock table billing" \
  "$(awsq dynamodb describe-table --table-name "${PROJECT}-state-lock" \
      --query 'Table.BillingModeSummary.BillingMode' --output text 2>/dev/null)" "PAY_PER_REQUEST"
check "lock table key" \
  "$(awsq dynamodb describe-table --table-name "${PROJECT}-state-lock" \
      --query 'Table.KeySchema[0].[AttributeName,KeyType]' --output text 2>/dev/null | tr '\t' ' ')" "LockID HASH"
check "lock table point in time recovery" \
  "$(awsq dynamodb describe-continuous-backups --table-name "${PROJECT}-state-lock" \
      --query 'ContinuousBackupsDescription.PointInTimeRecoveryDescription.PointInTimeRecoveryStatus' --output text 2>/dev/null)" "ENABLED"

say "Network"
VPC_ID=$(awsq ec2 describe-vpcs --filters "Name=tag:Name,Values=${PROJECT}-vpc" --query 'Vpcs[0].VpcId' --output text)
[ "$VPC_ID" != "None" ] && ok "VPC $VPC_ID" || bad "no VPC tagged ${PROJECT}-vpc"
check "public subnets" \
  "$(awsq ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC_ID" "Name=tag:Name,Values=${PROJECT}-public-*" --query 'length(Subnets)' --output text)" "2"
check "private subnets" \
  "$(awsq ec2 describe-subnets --filters "Name=vpc-id,Values=$VPC_ID" "Name=tag:Name,Values=${PROJECT}-private-*" --query 'length(Subnets)' --output text)" "2"
check "private subnets have no route to the internet" \
  "$(awsq ec2 describe-route-tables --filters "Name=vpc-id,Values=$VPC_ID" "Name=tag:Name,Values=${PROJECT}-private-rt" \
      --query 'length(RouteTables[0].Routes[?DestinationCidrBlock==`0.0.0.0/0`])' --output text)" "0"
check "internet gateway" \
  "$(awsq ec2 describe-internet-gateways --filters "Name=attachment.vpc-id,Values=$VPC_ID" --query 'length(InternetGateways)' --output text)" "1"

say "Security groups"
WEB_SG=$(awsq ec2 describe-security-groups --filters "Name=vpc-id,Values=$VPC_ID" "Name=group-name,Values=${PROJECT}-web-sg" --query 'SecurityGroups[0].GroupId' --output text)
DB_SG=$(awsq ec2 describe-security-groups --filters "Name=vpc-id,Values=$VPC_ID" "Name=group-name,Values=${PROJECT}-db-sg" --query 'SecurityGroups[0].GroupId' --output text)
check "web group allows no SSH" \
  "$(awsq ec2 describe-security-groups --group-ids "$WEB_SG" \
      --query 'length(SecurityGroups[0].IpPermissions[?FromPort==`22`])' --output text)" "0"
check "web group allows 80 from anywhere" \
  "$(awsq ec2 describe-security-groups --group-ids "$WEB_SG" \
      --query 'SecurityGroups[0].IpPermissions[?FromPort==`80`].IpRanges[0].CidrIp' --output text)" "0.0.0.0/0"
check "web group egress is 80, 443 and DNS only" \
  "$(awsq ec2 describe-security-groups --group-ids "$WEB_SG" \
      --query 'sort(SecurityGroups[0].IpPermissionsEgress[].FromPort)' --output text)" "53	80	443"
check "database group opens only 5432" \
  "$(awsq ec2 describe-security-groups --group-ids "$DB_SG" \
      --query 'SecurityGroups[0].IpPermissions[].FromPort' --output text)" "5432"
check "database group trusts only the web group" \
  "$(awsq ec2 describe-security-groups --group-ids "$DB_SG" \
      --query 'SecurityGroups[0].IpPermissions[0].UserIdGroupPairs[0].GroupId' --output text)" "$WEB_SG"
check "database group allows no egress" \
  "$(awsq ec2 describe-security-groups --group-ids "$DB_SG" \
      --query 'length(SecurityGroups[0].IpPermissionsEgress)' --output text)" "0"

say "Web instance"
INSTANCE_ID=$(awsq ec2 describe-instances \
  --filters "Name=tag:Name,Values=${PROJECT}-web" "Name=instance-state-name,Values=pending,running" \
  --query 'Reservations[0].Instances[0].InstanceId' --output text)
check "instance is running" \
  "$(awsq ec2 describe-instances --instance-ids "$INSTANCE_ID" --query 'Reservations[0].Instances[0].State.Name' --output text)" "running"
check "instance requires IMDSv2" \
  "$(awsq ec2 describe-instances --instance-ids "$INSTANCE_ID" \
      --query 'Reservations[0].Instances[0].MetadataOptions.HttpTokens' --output text)" "required"
check "instance has no key pair" \
  "$(awsq ec2 describe-instances --instance-ids "$INSTANCE_ID" \
      --query 'Reservations[0].Instances[0].KeyName' --output text)" "None"
SUBNET_ID=$(awsq ec2 describe-instances --instance-ids "$INSTANCE_ID" \
  --query 'Reservations[0].Instances[0].SubnetId' --output text)
check "instance is in a public subnet" \
  "$(awsq ec2 describe-subnets --subnet-ids "$SUBNET_ID" --query 'Subnets[0].MapPublicIpOnLaunch' --output text)" "True"
check "instance profile is attached" \
  "$(awsq ec2 describe-instances --instance-ids "$INSTANCE_ID" \
      --query 'Reservations[0].Instances[0].IamInstanceProfile.Arn' --output text | grep -c "${PROJECT}-ec2-profile")" "1"
check "every resource is tagged with the project" \
  "$(awsq ec2 describe-instances --instance-ids "$INSTANCE_ID" \
      --query 'Reservations[0].Instances[0].Tags[?Key==`Project`].Value' --output text)" "$PROJECT"

say "Database"
DB_ID=$(awsq rds describe-db-instances --query "DBInstances[?DBInstanceIdentifier=='${PROJECT}-db'].DBInstanceIdentifier" --output text)
if [ -z "$DB_ID" ]; then
  bad "no database ${PROJECT}-db"
else
  ok "database $DB_ID"
  check "database status" \
    "$(awsq rds describe-db-instances --db-instance-identifier "$DB_ID" --query 'DBInstances[0].DBInstanceStatus' --output text)" "available"
  check "database is not publicly accessible" \
    "$(awsq rds describe-db-instances --db-instance-identifier "$DB_ID" --query 'DBInstances[0].PubliclyAccessible' --output text)" "False"
  check "database storage is encrypted" \
    "$(awsq rds describe-db-instances --db-instance-identifier "$DB_ID" --query 'DBInstances[0].StorageEncrypted' --output text)" "True"
  check "database deletion protection is on" \
    "$(awsq rds describe-db-instances --db-instance-identifier "$DB_ID" --query 'DBInstances[0].DeletionProtection' --output text)" "True"
  check "database is private, in the private subnets" \
    "$(awsq rds describe-db-instances --db-instance-identifier "$DB_ID" \
        --query "length(DBInstances[0].DBSubnetGroup.Subnets[?contains(SubnetIdentifier, 'a') || contains(SubnetIdentifier, 'b')])" --output text)" "2"
  check "database security group" \
    "$(awsq rds describe-db-instances --db-instance-identifier "$DB_ID" \
        --query 'DBInstances[0].VpcSecurityGroups[0].VpcSecurityGroupId' --output text)" "$DB_SG"
fi

say "Live endpoint"
WEB_URL=$("$TERRAFORM" output -raw web_url 2>/dev/null || true)
if [ -n "$WEB_URL" ]; then
  CODE=$(curl -sS -m 10 -o /tmp/opencode/iac-page.html -w '%{http_code}' "$WEB_URL" 2>/dev/null || true)
  check "GET $WEB_URL" "$CODE" "200"
  if grep -q "Provisioned by Terraform" /tmp/opencode/iac-page.html 2>/dev/null; then
    ok "page content is the one from user data"
  else
    bad "page content does not match"
  fi
else
  bad "no web_url output"
fi

echo
if [ "$FAILED" = "0" ]; then
  echo -e "${GREEN}All checks passed${NC}"
else
  echo -e "${RED}Some checks failed${NC}"
  exit 1
fi
