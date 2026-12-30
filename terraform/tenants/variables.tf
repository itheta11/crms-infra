variable "aws_profile" {
  description = "AWS CLI profile for local runs. Leave null in CI (OIDC credentials from the environment)."
  type        = string
  default     = null
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "environment" {
  type = string
}

variable "cluster_name" {
  description = "Existing EKS cluster (created by terraform/platform). Looked up by name, never by module output."
  type        = string
}

variable "tags" {
  description = "Must equal terraform/platform var.tags (the tenant resources were created there with these tags)."
  type        = map(string)
  default     = {}
}

variable "tenants_dir" {
  description = "Directory containing <tenant>/tenant.yaml files (single source of truth, shared with GitOps)."
  type        = string
  default     = "../../gitops/tenants"
}

################################################################################
# Guard rails (WP-17). Values: envs/<env>.guardrails.tfvars.json - the SAME file feeds
# terraform/ci/tenant-apply, whose IAM policy enforces the same lists for the CI role.
# Changing them = a PR reviewed by the platform team + a manual apply of the CI stack.
################################################################################

# RECONSTRUCTED: long lines below were cut off at the right edge of the photos. Filled in: the descriptions after
# "manual change by t", "arn:...:policy/", "no cluster prefix," and "never get a tenant"; the regexes after
# "policy/[A-Za-z0" and "(?i)(Administrato"; the message after "admin / *FullAccess p".
variable "tenant_managed_policy_allowlist" {
  description = "Managed policy ARNs any tenant may list in tenant.yaml aws.managedPolicyArns. Anything else is a manual change by the platform team."
  type        = list(string)

  validation {
    condition     = alltrue([for a in var.tenant_managed_policy_allowlist : can(regex("^arn:aws:iam::(aws|[0-9]{12}):policy/[A-Za-z0-9+=,.@_/-]+$", a))])
    error_message = "tenant_managed_policy_allowlist: every entry must be an IAM managed policy ARN."
  }
  validation {
    condition = alltrue([
      for a in var.tenant_managed_policy_allowlist :
      !can(regex("(?i)(AdministratorAccess|PowerUserAccess|IAMFullAccess|FullAccess)$", a))
    ])
    error_message = "tenant_managed_policy_allowlist: admin / *FullAccess policies are never allowed for tenants."
  }
}

variable "tenant_managed_policy_exceptions" {
  description = "Per-tenant extra managed policy ARNs (grandfathered or reviewed one-offs), e.g. { sample-store = [\"arn:...:policy/crms-app-store-feed-read\"] }."
  type        = map(list(string))
  default     = {}

  validation {
    condition = alltrue(flatten([
      for t, arns in var.tenant_managed_policy_exceptions : [
        for a in arns : can(regex("^arn:aws:iam::(aws|[0-9]{12}):policy/[A-Za-z0-9+=,.@_/-]+$", a)) && !can(regex("(?i)(AdministratorAccess|PowerUserAccess|IAMFullAccess|FullAccess)$", a))
      ]
    ]))
    error_message = "tenant_managed_policy_exceptions: every entry must be an IAM managed policy ARN, never an admin / *FullAccess policy."
  }
}

################################################################################
# Image push (WP-16 Addendum A2): tenant.yaml images.pushFrom
################################################################################

variable "github_org" {
  description = "Only repos in this GitHub organisation may push tenant images."
  type        = string
  default     = "your-org"
}

variable "github_org_id" {
  description = "Numeric id of github_org (immutable OIDC subjects: repo:<org>@<orgId>/<repo>@<repoId>)."
  type        = string
  # PLACEHOLDER: replace with the numeric id of your GitHub organisation (gh api orgs/<org> --jq .id).
  default = "000000000"
}

variable "manage_tenant_images" {
  description = "Create the ECR repositories tenants/<name> and the GitHub push roles (images.tf). ECR names have no cluster prefix, so only one cluster per account and region may manage them."
  type        = bool
  default     = true
}

variable "ecr_keep_images" {
  description = "Images kept per tenant ECR repository (older ones expire)."
  type        = number
  default     = 50
}

variable "platform_admin_role_arns" {
  description = "Same as terraform/platform: these principals already have a cluster-admin access entry, so they never get a tenant viewer entry."
  type        = list(string)
  default     = []
}
