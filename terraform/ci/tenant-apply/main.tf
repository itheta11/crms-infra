################################################################################
# RECONSTRUCTED: original lines 2-12 of this header and everything after line 69 ("StateReadWrite") were not photographed.
# The role that .github/workflows/tenant-apply.yml assumes (crms-infra@main only) to apply terraform/tenants.
# It may touch only the tenant stack's state, <cluster>-tenant-* roles, the tenants' pod identity associations and
# access entries, and ECR tenants/*. It deliberately has no delete rights: a removal is applied by hand.
# The managed policies it may attach are the ones in terraform/tenants/envs/<env>.guardrails.tfvars.json.
################################################################################

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}

locals {
  account_id = data.aws_caller_identity.current.account_id
  p          = data.aws_partition.current.partition

  tenant_roles       = "arn:${local.p}:iam::${local.account_id}:role/${var.cluster_name}-tenant-*"
  cluster_arn        = "arn:${local.p}:eks:${var.region}:${local.account_id}:cluster/${var.cluster_name}"
  pod_identity_arns  = "arn:${local.p}:eks:${var.region}:${local.account_id}:podidentityassociation/${var.cluster_name}/*"
  access_entry_arns  = "arn:${local.p}:eks:${var.region}:${local.account_id}:access-entry/${var.cluster_name}/*"
  ecr_tenant_repos   = "arn:${local.p}:ecr:${var.region}:${local.account_id}:repository/tenants/*"
  state_object       = "arn:${local.p}:s3:::${var.state_bucket}/${var.tenants_state_key}"
  eks_view_policy    = "arn:${local.p}:eks::aws:cluster-access-policy/AmazonEKSViewPolicy"
  exceptions_by_role = { for t, arns in var.tenant_managed_policy_exceptions : t => arns if length(arns) > 0 }
}

data "aws_iam_policy_document" "trust" {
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
      values   = [var.github_sub]
    }
  }
}

data "aws_iam_policy_document" "tenant_apply" {
  ##### Terraform state: the tenant stack's object only #####
  statement {
    sid       = "StateList"
    actions   = ["s3:ListBucket"]
    resources = ["arn:${local.p}:s3:::${var.state_bucket}"]
    condition {
      test     = "StringLike"
      variable = "s3:prefix"
      values   = [var.tenants_state_key, "${var.tenants_state_key}.tflock", "env:/*"]
    }
  }
  statement {
    sid = "StateReadWrite"
    # RECONSTRUCTED from here to the end of the file. Review these permissions before you apply them.
    actions   = ["s3:GetObject", "s3:PutObject"]
    resources = [local.state_object, "${local.state_object}.tflock"]
  }
  statement {
    sid       = "StateUnlock"
    actions   = ["s3:DeleteObject"]
    resources = ["${local.state_object}.tflock"]
  }

  ##### IAM: tenant roles only #####
  statement {
    sid = "TenantRoles"
    actions = [
      "iam:CreateRole", "iam:GetRole", "iam:UpdateRole", "iam:UpdateRoleDescription", "iam:UpdateAssumeRolePolicy",
      "iam:TagRole", "iam:UntagRole", "iam:ListRoleTags", "iam:ListRolePolicies", "iam:ListAttachedRolePolicies",
      "iam:ListInstanceProfilesForRole", "iam:GetRolePolicy", "iam:PutRolePolicy",
    ]
    resources = [local.tenant_roles]
  }
  dynamic "statement" {
    for_each = length(var.tenant_managed_policy_allowlist) > 0 ? [1] : []
    content {
      sid       = "AttachAllowlistedPolicies"
      actions   = ["iam:AttachRolePolicy"]
      resources = [local.tenant_roles]
      condition {
        test     = "ArnEquals"
        variable = "iam:PolicyARN"
        values   = var.tenant_managed_policy_allowlist
      }
    }
  }
  dynamic "statement" {
    for_each = local.exceptions_by_role
    content {
      actions   = ["iam:AttachRolePolicy"]
      resources = ["arn:${local.p}:iam::${local.account_id}:role/${var.cluster_name}-tenant-${statement.key}"]
      condition {
        test     = "ArnEquals"
        variable = "iam:PolicyARN"
        values   = statement.value
      }
    }
  }
  statement {
    sid       = "PassTenantRolesToPodIdentity"
    actions   = ["iam:PassRole"]
    resources = [local.tenant_roles]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["pods.eks.amazonaws.com"]
    }
  }
  statement {
    sid       = "FindExternalSecretsRole"
    actions   = ["iam:ListRoles"]
    resources = ["*"]
  }
  statement {
    sid       = "ReadGithubOidcProvider"
    actions   = ["iam:ListOpenIDConnectProviders", "iam:GetOpenIDConnectProvider"]
    resources = ["*"]
  }

  ##### EKS: pod identity associations + read-only access entries #####
  statement {
    sid = "ClusterReadAndCreate"
    actions = [
      "eks:DescribeCluster", "eks:ListPodIdentityAssociations", "eks:CreatePodIdentityAssociation",
      "eks:ListAccessEntries", "eks:CreateAccessEntry",
    ]
    resources = [local.cluster_arn]
  }
  statement {
    sid = "PodIdentityAndAccessEntries"
    actions = [
      "eks:DescribePodIdentityAssociation", "eks:UpdatePodIdentityAssociation",
      "eks:DescribeAccessEntry", "eks:ListAssociatedAccessPolicies", "eks:TagResource", "eks:ListTagsForResource",
    ]
    resources = [local.pod_identity_arns, local.access_entry_arns]
  }
  statement {
    sid       = "ViewPolicyInNamespacesOnly"
    actions   = ["eks:AssociateAccessPolicy"]
    resources = [local.access_entry_arns]
    condition {
      test     = "ArnEquals"
      variable = "eks:policyArn"
      values   = [local.eks_view_policy]
    }
    condition {
      test     = "StringEquals"
      variable = "eks:accessScope"
      values   = ["namespace"]
    }
  }

  ##### ECR: tenants/* repositories #####
  statement {
    sid = "TenantRepositories"
    actions = [
      "ecr:CreateRepository", "ecr:DescribeRepositories", "ecr:ListTagsForResource", "ecr:TagResource",
      "ecr:PutLifecyclePolicy", "ecr:GetLifecyclePolicy", "ecr:PutImageScanningConfiguration", "ecr:PutImageTagMutability",
    ]
    resources = [local.ecr_tenant_repos]
  }
}

resource "aws_iam_role" "tenant_apply" {
  name                 = "crms-infra-tenant-apply"
  description          = "GitHub Actions (crms-infra@main, tenant-apply.yml): apply terraform/tenants"
  assume_role_policy   = data.aws_iam_policy_document.trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "tenant_apply" {
  name   = "tenant-apply"
  role   = aws_iam_role.tenant_apply.id
  policy = data.aws_iam_policy_document.tenant_apply.json
}
