################################################################################
# Secrets for platform tools (WP-04): Alertmanager (Teams delivery), and later
# Argo CD / Grafana sign-in.
#
#   * IAM role <cluster>-platform-secrets
#       - assumed ONLY by the External Secrets Operator controller role
#       - may read ONLY Secrets Manager secrets under <cluster>/platform/*
#   * Used by the SecretStore "platform" in the `monitoring` and `argocd`
#     namespaces (gitops/charts/platform-secrets). Its ARN reaches Argo CD as the
#     cluster annotation platform_secrets_role_arn (argocd.tf).
#
# Same pattern as the tenant roles (terraform/tenants/roles.tf): the ESO controller itself has
# no secret access; it can only switch into roles like this one.
# Plan only - the user / orchestrator applies.
################################################################################

locals {
  platform_secrets_role_name = "${var.cluster_name}-platform-secrets"
  # Built as a string (not a resource reference): the ESO policy needs it and this
  # role trusts the ESO role, so a reference would be a dependency cycle.
  platform_secrets_role_arn = "arn:${local.partition}:iam::${local.account_id}:role/${local.platform_secrets_role_name}"
}

data "aws_iam_policy_document" "platform_secrets_trust" {
  statement {
    sid     = "ExternalSecretsOperator"
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "AWS"
      identifiers = [module.external_secrets_pod_identity.iam_role_arn]
    }
  }
}

resource "aws_iam_role" "platform_secrets" {
  name = local.platform_secrets_role_name
  # RECONSTRUCTED: the end of the next line (after "External Secrets O") was cut off in the photo
  description          = "Read-only access to ${var.cluster_name}/platform/* secrets for platform tools (via External Secrets Operator)"
  assume_role_policy   = data.aws_iam_policy_document.platform_secrets_trust.json
  max_session_duration = 3600

  tags = local.tags
}

data "aws_iam_policy_document" "platform_secrets" {
  statement {
    sid = "ReadPlatformSecrets"
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret",
    ]
    # the end of the next line was cut off in the photo; "/platform/*" is stated in the header above
    resources = ["arn:${local.partition}:secretsmanager:${var.region}:${local.account_id}:secret:${var.cluster_name}/platform/*"]
  }
}

resource "aws_iam_role_policy" "platform_secrets" {
  name   = "secrets"
  role   = aws_iam_role.platform_secrets.id
  policy = data.aws_iam_policy_document.platform_secrets.json
}
