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
  default     = "repo:your-org@138891857/sample-users@1452362940"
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
