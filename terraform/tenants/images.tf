# RECONSTRUCTED: this file is in the explorer tree but its content was not photographed.
# Written from variables.tf, outputs.tf and roles.tf. tenant.yaml:
#   images.pushFrom: { repo: <name>, repoId: <numeric id> }   the team's repo (main) pushes with its own role
#   images.builtBy: platform                                  sample-eks-store builds and pushes; no team role
# The shape of pushFrom (repo + repoId) is a guess.

locals {
  image_tenants = {
    for k, t in local.tenants : k => t
    if var.manage_tenant_images && (try(t.images.pushFrom, null) != null || try(t.images.builtBy, "") == "platform")
  }
  push_tenants = { for k, t in local.image_tenants : k => t if try(t.images.pushFrom, null) != null }
}

data "aws_iam_openid_connect_provider" "github" {
  count = length(local.push_tenants) > 0 ? 1 : 0
  url   = "https://token.actions.githubusercontent.com"
}

resource "aws_ecr_repository" "tenant" {
  for_each             = local.image_tenants
  name                 = "tenants/${each.key}"
  image_tag_mutability = "IMMUTABLE"
  image_scanning_configuration { scan_on_push = true }
  encryption_configuration { encryption_type = "AES256" }
  tags = { "crms.io/tenant" = each.key }
}

resource "aws_ecr_lifecycle_policy" "tenant" {
  for_each   = aws_ecr_repository.tenant
  repository = each.value.name
  policy = jsonencode({
    rules = [{
      rulePriority = 1
      description  = "keep the last ${var.ecr_keep_images} images"
      selection    = { tagStatus = "any", countType = "imageCountMoreThan", countNumber = var.ecr_keep_images }
      action       = { type = "expire" }
    }]
  })
}

data "aws_iam_policy_document" "ecr_push_trust" {
  for_each = local.push_tenants
  statement {
    actions = ["sts:AssumeRoleWithWebIdentity"]
    principals {
      type        = "Federated"
      identifiers = [data.aws_iam_openid_connect_provider.github[0].arn]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:aud"
      values   = ["sts.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "token.actions.githubusercontent.com:sub"
      values = [
        "repo:${var.github_org}@${var.github_org_id}/${each.value.images.pushFrom.repo}@${each.value.images.pushFrom.repoId}:ref:refs/heads/main",
      ]
    }
  }
}

data "aws_iam_policy_document" "ecr_push" {
  for_each = local.push_tenants
  statement {
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
  }
  statement {
    actions = [
      "ecr:BatchCheckLayerAvailability", "ecr:BatchGetImage", "ecr:CompleteLayerUpload",
      "ecr:DescribeImages", "ecr:InitiateLayerUpload", "ecr:PutImage", "ecr:UploadLayerPart",
    ]
    resources = [aws_ecr_repository.tenant[each.key].arn]
  }
}

resource "aws_iam_role" "ecr_push" {
  for_each             = local.push_tenants
  name                 = "${local.tenant_role_name_prefix}${each.key}-ecr-push"
  description          = "GitHub Actions: push images of tenant ${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.ecr_push_trust[each.key].json
  max_session_duration = 3600
  tags                 = { "crms.io/tenant" = each.key }
}

resource "aws_iam_role_policy" "ecr_push" {
  for_each = local.push_tenants
  name     = "ecr-push"
  role     = aws_iam_role.ecr_push[each.key].id
  policy   = data.aws_iam_policy_document.ecr_push[each.key].json
}
