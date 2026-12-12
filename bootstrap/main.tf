terraform {
  required_version = ">= 1.6.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.0"
    }
  }
}

provider "aws" {
  region = var.region

  default_tags {
    tags = {
      Project     = var.project_name
      ManagedBy   = "opencode"
      Environment = "bootstrap"
      Tool        = "terraform"
    }
  }
}

# ---------------------------------------------------------------------------
# State bucket
#
# The original project creates this with a handful of aws s3api calls and a
# DynamoDB create-table. That works once and is then undocumented drift: a
# second person cannot rebuild it, and nothing records that versioning or
# encryption were ever enabled. This is the same bucket, described as code.
# ---------------------------------------------------------------------------
resource "aws_s3_bucket" "state" {
  bucket = "${var.project_name}-state-${data.aws_caller_identity.current.account_id}"

  # terraform destroy cannot remove a bucket with objects in it. Leaving this
  # true means the teardown in cleanup.sh actually completes; the versioning
  # below is what protects state from an accidental overwrite.
  force_destroy = true
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket_versioning" "state" {
  bucket = aws_s3_bucket.state.id

  versioning_configuration {
    status = "Enabled"
  }
}

resource "aws_s3_bucket_server_side_encryption_configuration" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    apply_server_side_encryption_by_default {
      sse_algorithm = "AES256"
    }
    bucket_key_enabled = true
  }
}

resource "aws_s3_bucket_public_access_block" "state" {
  bucket = aws_s3_bucket.state.id

  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_s3_bucket_ownership_controls" "state" {
  bucket = aws_s3_bucket.state.id

  rule {
    object_ownership = "BucketOwnerEnforced"
  }
}

# State contains the database password in clear text, so refusing every
# unencrypted request is not optional.
data "aws_iam_policy_document" "state_tls_only" {
  statement {
    sid    = "DenyUnencryptedTransport"
    effect = "Deny"

    principals {
      type        = "*"
      identifiers = ["*"]
    }

    actions   = ["s3:*"]
    resources = ["${aws_s3_bucket.state.arn}", "${aws_s3_bucket.state.arn}/*"]

    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state_tls_only" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state_tls_only.json

  depends_on = [aws_s3_bucket_public_access_block.state]
}

# ---------------------------------------------------------------------------
# Lock table
#
# Terraform 1.10 and later can lock through S3 itself with use_lockfile, which
# would remove this table. It is kept because the point of this project is the
# DynamoDB locking pattern the brief asks for.
# ---------------------------------------------------------------------------
resource "aws_dynamodb_table" "lock" {
  name         = "${var.project_name}-state-lock"
  billing_mode = "PAY_PER_REQUEST"
  hash_key     = "LockID"

  attribute {
    name = "LockID"
    type = "S"
  }

  point_in_time_recovery {
    enabled = true
  }

  server_side_encryption {
    enabled = true
  }
}
