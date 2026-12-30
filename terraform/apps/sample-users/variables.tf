variable "aws_profile" { type = string }
variable "region" { type = string }
variable "environment" { type = string }

variable "github_org" {
  type    = string
  default = "your-org"
}

variable "github_sub_prefix" {
  # RECONSTRUCTED: the end of the next line (after "oidc/customizatio") was cut off in the photo
  description = "OIDC sub prefix of sample-users (repo uses immutable subjects: gh api repos/<org>/<repo>/actions/oidc/customization/sub)."
  type        = string
  # PLACEHOLDER: replace the numeric GitHub organisation id (000000000) and repo id.
  default = "repo:your-org@000000000/sample-users@000000002"
}

variable "ecr_repositories" {
  description = "Images built by sample-users (deploy-eks.yml): today's app + the Platform deployables (job `deployables`)."
  type        = list(string)
  default     = ["crms/sample-users-web", "crms/platform-web", "crms/platform-orchestrator", "crms/platform-hosting-controller"]
}

variable "push_refs" {
  description = "Branches of sample-users allowed to push images."
  type        = list(string)
  default     = ["main"]
}
