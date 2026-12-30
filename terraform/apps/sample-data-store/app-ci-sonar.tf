################################################################################
# WP-28i / USER-STEPS U23 (2): SonarQube settings for the app repos' SEMS check, read from Secrets Manager through
# GitHub OIDC by ONE job: the `sonarqube` job of sample-data-store/.github/workflows/app-security-reusable.yml
# (called by .github/workflows/security.yml, which the portal's SEMS check adds to each app repo). App code cannot
# read the token: the trust needs that reusable workflow as job_workflow_ref, and the role reads one secret only.
#
# The secret VALUE is never in Terraform (state): it is put with `aws secretsmanager put-secret-value` (JSON keys
# SONAR_TOKEN, SONAR_HOST_URL). User decision 2026-11-16: "pull the token ourselves" (no GitHub secrets per repo).
################################################################################

variable "app_ci_sub_pattern" {
  description = "OIDC subjects allowed (immutable subjects of the org's repos)."
  type        = string
  # PLACEHOLDER: replace the numeric GitHub organisation id (000000000).
  default = "repo:your-org@000000000/*"
}

variable "app_ci_job_workflow_ref" {
  # RECONSTRUCTED: the end of the next line (after "U23 step 5") was cut off in the photo
  description = "The only workflow that may read the Sonar settings (job_workflow_ref claim). Empty = no such condition (U23 step 5)."
  type        = string
  default     = "your-org/sample-data-store/.github/workflows/app-security-reusable.yml@*"
}

resource "aws_secretsmanager_secret" "app_ci_sonar" {
  name = "crms/app-ci/sonar"
  # RECONSTRUCTED: the end of the next line (after "outside Terra") was cut off in the photo
  description             = "SonarQube settings for the app repos' SEMS check (SONAR_TOKEN, SONAR_HOST_URL). Value set outside Terraform."
  recovery_window_in_days = 7
}

data "aws_iam_policy_document" "app_ci_secrets_trust" {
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
      test     = "StringLike"
      variable = "token.actions.githubusercontent.com:sub"
      values   = [var.app_ci_sub_pattern]
    }
    dynamic "condition" {
      for_each = var.app_ci_job_workflow_ref == "" ? [] : [var.app_ci_job_workflow_ref]
      content {
        test     = "StringLike"
        variable = "token.actions.githubusercontent.com:job_workflow_ref"
        values   = [condition.value]
      }
    }
  }
}

data "aws_iam_policy_document" "app_ci_secrets" {
  statement {
    sid       = "ReadSonarSettings"
    actions   = ["secretsmanager:GetSecretValue"]
    resources = [aws_secretsmanager_secret.app_ci_sonar.arn]
  }
}

resource "aws_iam_role" "app_ci_secrets" {
  name                 = "crms-app-ci-secrets"
  description          = "GitHub Actions: app-security-reusable.yml sonarqube job reads crms/app-ci/sonar (U23)"
  assume_role_policy   = data.aws_iam_policy_document.app_ci_secrets_trust.json
  max_session_duration = 3600
}

resource "aws_iam_role_policy" "app_ci_secrets" {
  name   = "read-sonar-settings"
  role   = aws_iam_role.app_ci_secrets.id
  policy = data.aws_iam_policy_document.app_ci_secrets.json
}

output "app_ci_secrets_role_arn" {
  description = "Default of CRMS_CI_SECRETS_ROLE in app-security-reusable.yml"
  value       = aws_iam_role.app_ci_secrets.arn
}
