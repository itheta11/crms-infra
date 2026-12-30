# RECONSTRUCTED: this file is in the explorer tree but its content was not photographed.
# Written from variables.tf, outputs.tf and roles.tf. tenant.yaml:
#   images.pushFrom: { repo: <org>/<name>, githubSub: "repo:<org>@<orgId>/<name>@<repoId>" }   the team's repo (main) pushes with its own role
#   images.builtBy: platform                                  sample-eks-store builds and pushes; no team role
# Exactly one of the two; the shape and the githubSub rule are in docs/tenant-onboarding.md section 1.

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
        "${each.value.images.pushFrom.githubSub}:ref:refs/heads/main",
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
    # Not aws_ecr_repository.tenant[...].arn: unknown for a new tenant, and scripts/tenant-plan-guard.py blocks an unknown policy.
    resources = ["arn:${local.partition}:ecr:${var.region}:${local.account_id}:repository/tenants/${each.key}"]
  }
}

resource "aws_iam_role" "ecr_push" {
  for_each             = local.push_tenants
  name                 = "${local.tenant_role_name_prefix}${each.key}-ecr-push"
  description          = "GitHub Actions: push images of tenant ${each.key}"
  assume_role_policy   = data.aws_iam_policy_document.ecr_push_trust[each.key].json
  max_session_duration = 3600
  tags                 = { "crms.io/tenant" = each.key }

  lifecycle {
    precondition {
      condition = (
        startswith(try(each.value.images.pushFrom.repo, ""), "${var.github_org}/") &&
        can(regex("^repo:${var.github_org}@${var.github_org_id}/[A-Za-z0-9._-]+@[0-9]+$", each.value.images.pushFrom.githubSub)) &&
        try(startswith(each.value.images.pushFrom.githubSub, "repo:${var.github_org}@${var.github_org_id}/${trimprefix(each.value.images.pushFrom.repo, "${var.github_org}/")}@"), false)
      )
      error_message = "gitops/tenants/${each.key}/tenant.yaml: images.pushFrom needs repo ${var.github_org}/<name> and githubSub repo:${var.github_org}@${var.github_org_id}/<name>@<repo id>."
    }
    precondition {
      condition     = try(each.value.images.builtBy, null) == null
      error_message = "gitops/tenants/${each.key}/tenant.yaml: images takes exactly one of pushFrom and builtBy."
    }
  }
}

resource "aws_iam_role_policy" "ecr_push" {
  for_each = local.push_tenants
  name     = "ecr-push"
  role     = aws_iam_role.ecr_push[each.key].id
  policy   = data.aws_iam_policy_document.ecr_push[each.key].json
}
