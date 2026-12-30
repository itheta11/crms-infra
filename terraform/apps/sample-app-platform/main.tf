################################################################################
# AWS resources for sample-app-platform on EKS (tenants `sample-store`, `onboarding`).
#
#   * ECR repositories + a GitHub OIDC role that only crms-app-catalogue@main can
#     assume to push images (eks-images.yml).
#   * S3 bucket for the App Store catalogue feeds:
#       <prefix>/vdi/*         written ONLY by crms-vdi-store        (environment store-publish)
#       <prefix>/databricks/*  written ONLY by sample-data-store (environment store-publish)
#     read by the `sample-store` tenant role via the managed policy below
#     (referenced from gitops/tenants/sample-store/tenant.yaml → aws.managedPolicyArns).
#   * (Aurora access moved to terraform/data/catalogue-audit.)
#
# Apply order on first setup: this stack (policy must exist) → platform (tenant
# roles) → this stack again (picks up node_security_group_id for the Aurora rule).
################################################################################

data "aws_caller_identity" "current" {}

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

data "terraform_remote_state" "platform" {
  backend = "s3"
  config = {
    bucket  = var.platform_state_bucket
    key     = var.platform_state_key
    region  = var.region
    profile = var.aws_profile
  }
  defaults = {
    node_security_group_id = ""
  }
}

locals {
  account_id = data.aws_caller_identity.current.account_id
  oidc_arn   = data.aws_iam_openid_connect_provider.github.arn
}

# ------------------------------------------------------------------ ECR
resource "aws_ecr_repository" "app" {
  for_each             = toset(var.ecr_repositories)
  name                 = each.value
  image_tag_mutability = "IMMUTABLE"
  image_scanning_configuration { scan_on_push = true }
  encryption_configuration { encryption_type = "AES256" }
}

resource "aws_ecr_lifecycle_policy" "app" {
  for_each   = aws_ecr_repository.app
  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "keep the last 50 images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = 50 }
      action       = { type = "expire" }
    }]
  })
}

data "aws_iam_policy_document" "ecr_push_trust" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${var.github_sub_prefixes["crms-app-catalogue"]}:ref:refs/heads/main"]
    }
  }
}

data "aws_iam_policy_document" "ecr_push" {
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload",
      "ecr:DescribeImages", "ecr:InitiateLayerUpload", "ecr:PutImage", "ecr:UploadLayerPart",
    ]
    resources = [for r in aws_ecr_repository.app : r.arn]
  }
}

resource "aws_iam_role" "ecr_push" {
  name                 = "sample-app-platform-ecr-push"
  description          = "GitHub Actions (crms-app-catalogue@main): push App Store / Onboarding images"
  assume_role_policy   = data.aws_iam_policy_document.ecr_push_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "ecr_push" {
  name   = "ecr-push"
  role   = aws_iam_role.ecr_push.id
  policy = data.aws_iam_policy_document.ecr_push.json
}

# ------------------------------------------------------------------ S3 feeds
resource "aws_s3_bucket" "feeds" {
  bucket = var.feed_bucket_name
}

# No bucket-level aws_s3_bucket_public_access_block: an AWS@corporate SCP denies
# s3:PutBucketPublicAccessBlock. Public access is blocked ACCOUNT-wide by the
# landing zone (all four settings) and new buckets default to all four as well.

resource "aws_s3_bucket_ownership_controls" "feeds" {
  bucket = aws_s3_bucket.feeds.id
  rule { object_ownership = "BucketOwnerEnforced" }
}

resource "aws_s3_bucket_versioning" "feeds" {
  bucket = aws_s3_bucket.feeds.id
  versioning_configuration { status = "Enabled" } # every published feed is kept → easy rollback / audit
}

resource "aws_s3_bucket_server_side_encryption_configuration" "feeds" {
  bucket = aws_s3_bucket.feeds.id
  rule {
    apply_server_side_encryption_by_default { sse_algorithm = "AES256" }
  }
}

resource "aws_s3_bucket_lifecycle_configuration" "feeds" {
  bucket = aws_s3_bucket.feeds.id
  rule {
    id     = "expire-old-feed-versions"
    status = "Enabled"
    filter {}
    noncurrent_version_expiration { noncurrent_days = 365 }
  }
}

data "aws_iam_policy_document" "feeds_bucket" {
  statement {
    sid       = "TlsOnly"
    effect    = "Deny"
    actions   = ["s3:*"]
    resources = [aws_s3_bucket.feeds.arn, "${aws_s3_bucket.feeds.arn}/*"]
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

resource "aws_s3_bucket_policy" "feeds" {
  bucket = aws_s3_bucket.feeds.id
  policy = data.aws_iam_policy_document.feeds_bucket.json
}

# One publisher role per platform; each can write ONLY its own prefix
# (+ <prefix>/all/* for var.feed_all_publisher: the one merged catalogue, WP-22a).
data "aws_iam_policy_document" "publisher_trust" {
  for_each = var.feed_publishers
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [local.oidc_arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${var.github_sub_prefixes[each.value]}:environment:store-publish"]
    }
  }
}

resource "aws_iam_role" "publisher" {
  for_each = var.feed_publishers
  name     = "crms-app-store-feed-publisher-${each.key}"
  # RECONSTRUCTED: the end of the next line (after "App Store") was cut off in the photo
  description          = "GitHub Actions (${each.value}, environment store-publish): publish the ${each.key} App Store feed"
  assume_role_policy   = data.aws_iam_policy_document.publisher_trust[each.key].json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "publisher" {
  for_each = var.feed_publishers
  name     = "publish-${each.key}-feed"
  role     = aws_iam_role.publisher[each.key].id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect = "Allow"
      Action = ["s3:PutObject", "s3:GetObject"]
      Resource = concat(
        ["${aws_s3_bucket.feeds.arn}/${var.feed_prefix}/${each.key}/*"],
        each.key == var.feed_all_publisher ? ["${aws_s3_bucket.feeds.arn}/${var.feed_prefix}/all/*"] : [],
      )
    }]
  })
}

# Read-only access for the `sample-store` tenant role (attached via tenant.yaml).
# Covers <prefix>/* — so also the WP-22a one catalogue in <prefix>/all/ (no change needed).
resource "aws_iam_policy" "feed_read" {
  name        = "crms-app-store-feed-read"
  description = "Read the App Store catalogue feeds (tenant sample-store)"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["s3:GetObject"]
      Resource = "${aws_s3_bucket.feeds.arn}/${var.feed_prefix}/*"
    }]
  })
}

# ------------------------------------------------------------------ Aurora access
# Moved to terraform/data/catalogue-audit (the whole Aurora cluster is managed there now). `removed` forgets the
# rule from THIS state without deleting it; the data stack imports it (sgr-00000000000000001).
# Apply terraform/data/catalogue-audit FIRST, then this stack.
removed {
  from = aws_vpc_security_group_ingress_rule.aurora_from_eks
  lifecycle {
    destroy = false
  }
}
