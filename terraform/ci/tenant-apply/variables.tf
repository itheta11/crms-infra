# RECONSTRUCTED: this file is in the explorer tree but its content was not photographed.
variable "aws_profile" { type = string }
variable "region" { type = string }
variable "environment" { type = string }
variable "cluster_name" { type = string }

variable "github_sub" {
  description = "Exact OIDC subject of this repo's main branch (gh api repos/<org>/<repo>/actions/oidc/customization/sub)."
  type        = string
}

variable "state_bucket" { type = string }
variable "tenants_state_key" { type = string }

# Values: ../../tenants/envs/<env>.guardrails.tfvars.json (the same file terraform/tenants uses)
variable "tenant_managed_policy_allowlist" { type = list(string) }
variable "tenant_managed_policy_exceptions" {
  type    = map(list(string))
  default = {}
}
