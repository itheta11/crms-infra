################################################################################
# RECONSTRUCTED: original lines 2-12 of this header were not photographed (only the end of the last sentence was).
# AWS resources for sample-eks-store ("Run a container"): GitHub OIDC roles that build, sign and read the
# container apps' images, and the KMS key that signs approved digests. The cluster verifies signatures with the
# ECR read role (terraform/platform pod-identity.tf). Nothing outside tenants/* is reachable from these roles.
################################################################################

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition
  # RECONSTRUCTED: the end of the next line (after "tenant_repository_prefix}") was cut off in the photo
  tenant_repos = "arn:${local.partition}:ecr:${var.region}:${local.account_id}:repository/${var.tenant_repository_prefix}*"
}

# Trust: sample-eks-store main branch only (workflow_dispatch / schedule / repository_dispatch all run on main).
data "aws_iam_policy_document" "main_only" {
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github.arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values   = ["${var.github_sub_prefix}:ref:refs/heads/main"]
    }
  }
}

# ------------------------------------------------------------------ build + sign
data "aws_iam_policy_document" "image_build" {
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid = "PushTenantImages"
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload", "ecr:DescribeImages",
      "ecr:GetDownloadUrlForLayer", "ecr:InitiateLayerUpload", "ecr:PutImage", "ecr:UploadLayerPart",
    ]
    resources = [local.tenant_repos]
  }
  statement {
    sid       = "SignApprovedDigests"
    actions   = ["kms:Sign", "kms:GetPublicKey", "kms:DescribeKey"]
    resources = [aws_kms_key.approve.arn]
  }
}

resource "aws_iam_role" "image_build" {
  name                 = "sample-eks-store-image-build"
  description          = "GitHub Actions (sample-eks-store@main): build/push tenants/* images and sign approved digests"
  assume_role_policy   = data.aws_iam_policy_document.main_only.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "image_build" {
  name   = "image-build"
  role   = aws_iam_role.image_build.id
  policy = data.aws_iam_policy_document.image_build.json
}

# ------------------------------------------------------------------ read (team build verify)
data "aws_iam_policy_document" "image_read" {
  statement {
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    sid = "ReadTenantImages"
    # RECONSTRUCTED: the end of the next line (after "ecr:DescribeImageScanFin") was cut off in the photo
    actions   = ["ecr:BatchGetImage", "ecr:DescribeImages", "ecr:GetDownloadUrlForLayer", "ecr:DescribeImageScanFindings"]
    resources = [local.tenant_repos]
  }
}

resource "aws_iam_role" "image_read" {
  name                 = "sample-eks-store-image-read"
  description          = "GitHub Actions (sample-eks-store@main): read tenants/* images (team build verify)"
  assume_role_policy   = data.aws_iam_policy_document.main_only.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "image_read" {
  name   = "image-read"
  role   = aws_iam_role.image_read.id
  policy = data.aws_iam_policy_document.image_read.json
}

# ------------------------------------------------------------------ signing key
data "aws_iam_policy_document" "approve_key" {
  statement {
    sid       = "AccountAdministers"
    actions   = ["kms:*"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["arn:${local.partition}:iam::${local.account_id}:root"]
    }
  }
  # Only the build role may sign. Everything else is denied Sign, even if an IAM policy allowed it.
  statement {
    sid       = "OnlyTheBuildRoleSigns"
    effect    = "Deny"
    actions   = ["kms:Sign"]
    resources = ["*"]
    principals {
      type        = "AWS"
      identifiers = ["*"]
    }
    condition {
      test     = "ArnNotEquals"
      variable = "aws:PrincipalArn"
      values   = ["arn:${local.partition}:iam::${local.account_id}:role/sample-eks-store-image-build"]
    }
  }
}

resource "aws_kms_key" "approve" {
  description              = "sample-eks-store: signs container images approved by the gates (cosign, Gate 12)"
  key_usage                = "SIGN_VERIFY"
  customer_master_key_spec = "ECC_NIST_P256"
  deletion_window_in_days  = 30
  policy                   = data.aws_iam_policy_document.approve_key.json
}

resource "aws_kms_alias" "approve" {
  name          = "alias/${var.signing_key_alias}"
  target_key_id = aws_kms_key.approve.key_id
}

data "aws_kms_public_key" "approve" {
  key_id = aws_kms_key.approve.arn
}
