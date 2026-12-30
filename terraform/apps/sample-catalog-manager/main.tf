################################################################################
# AWS resources for Unity Catalog Manager on EKS (tenant `sample-catalog`, repo sample-dbx-repo).
#
#   * ECR repository crms/unity-catalog-manager.
#   * GitHub OIDC role that ONLY sample-dbx-repo@<allowed refs> can assume to push that image
#     (.github/workflows/eks-image.yml).
#
# Not here (by design):
#   * Tenant IAM role / Pod Identity / SecretStore: platform stack, from gitops/tenants/sample-catalog/tenant.yaml.
#   * Secrets Manager values (crms-eks-poc/sample-catalog/*): written by
#     sample-dbx-repo/deploy/eks/bootstrap.sh (never in Terraform state).
#   * Databricks: SP sample-catalog-eks (app identity, not an admin).
################################################################################

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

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

# RECONSTRUCTED: original line 37 to the end was not photographed. Same as terraform/apps/sample-users/main.tf, which was
# (that file has the same lines 15-36, variables and outputs). The role name and description are adapted.
data "aws_iam_policy_document" "ecr_push_trust" {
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
      # GitHub IMMUTABLE subject (org/repo ids): a renamed or re-created repo cannot assume this role.
      values = [for r in var.push_refs : "${var.github_sub_prefix}:ref:refs/heads/${r}"]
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
  name                 = "sample-catalog-manager-ecr-push"
  description          = "GitHub Actions (sample-dbx-repo ${join("/", var.push_refs)}): push the unity-catalog-manager image"
  assume_role_policy   = data.aws_iam_policy_document.ecr_push_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "ecr_push" {
  name   = "ecr-push"
  role   = aws_iam_role.ecr_push.id
  policy = data.aws_iam_policy_document.ecr_push.json
}
