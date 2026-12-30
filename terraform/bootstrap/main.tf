################################################################################
# One-time bootstrap: remote state bucket for the platform root module.
# State locking uses S3 native lockfiles (Terraform >= 1.10) - no DynamoDB.
#
# Its own state lives in the bucket it creates (key bootstrap/terraform.tfstate):
#   first run ever : comment out the backend block, apply, restore it, then
#                    terraform init -backend-config=backend.hcl -migrate-state
#   afterwards     : terraform -chdir=terraform/bootstrap init -backend-config=backend.hcl
#                    terraform -chdir=terraform/bootstrap apply
################################################################################

terraform {
  required_version = ">= 1.10"
  backend "s3" {}
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.70"
    }
  }
}

variable "profile" {
  type    = string
  default = "default"
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "bucket_prefix" {
  type    = string
  default = "crms-eks-tfstate"
}

provider "aws" {
  profile = var.profile
  region  = var.region
  # AWS@corporate governance writes these tags and an SCP denies anyone else from
  # creating or deleting them: never manage them from Terraform.
  ignore_tags {
    keys = ["business_pbs_reference", "platform_operating_environment"]
  }

  default_tags {
    tags = {
      Project   = "crms-infra"
      ManagedBy = "terraform"
      Component = "tfstate"
    }
  }
}

data "aws_caller_identity" "current" {}

resource "aws_s3_bucket" "state" {
  bucket = "${var.bucket_prefix}-${data.aws_caller_identity.current.account_id}-${var.region}"

  lifecycle {
    prevent_destroy = true
  }
}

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
      sse_algorithm = "aws:kms"
    }
    bucket_key_enabled = true
  }
}

# Landing-zone SCPs deny s3:PutBucketPublicAccessBlock; the account-level block
# (all four settings = true) already applies. Enable only where allowed.
variable "manage_public_access_block" {
  type    = bool
  default = false
}

resource "aws_s3_bucket_public_access_block" "state" {
  count                   = var.manage_public_access_block ? 1 : 0
  bucket                  = aws_s3_bucket.state.id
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

resource "aws_s3_bucket_lifecycle_configuration" "state" {
  bucket = aws_s3_bucket.state.id
  rule {
    id     = "expire-noncurrent-state"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration {
      noncurrent_days = 90
    }
  }
}

data "aws_iam_policy_document" "state" {
  statement {
    sid     = "DenyInsecureTransport"
    effect  = "Deny"
    actions = ["s3:*"]
    resources = [
      aws_s3_bucket.state.arn,
      "${aws_s3_bucket.state.arn}/*",
    ]
    principals {
      type        = "*"
      identifiers = ["*"]
    }
    condition {
      test     = "Bool"
      variable = "aws:SecureTransport"
      values   = ["false"]
    }
  }
}

resource "aws_s3_bucket_policy" "state" {
  bucket = aws_s3_bucket.state.id
  policy = data.aws_iam_policy_document.state.json
}

output "state_bucket" {
  value = aws_s3_bucket.state.bucket
}
