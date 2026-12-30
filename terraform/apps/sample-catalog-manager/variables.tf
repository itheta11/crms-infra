variable "aws_profile" { type = string }
variable "region" { type = string }
variable "environment" { type = string }

variable "github_org" {
  type    = string
  default = "your-org"
}

variable "github_sub_prefix" {
  # RECONSTRUCTED: the end of the next line (after "oidc/customizatio") was cut off in the photo
  description = "OIDC sub prefix of sample-dbx-repo (repo uses immutable subjects: gh api repos/<org>/<repo>/actions/oidc/customization/sub)."
  type        = string
  default     = "repo:your-org@138891857/sample-dbx-repo@1452391898"
}

variable "ecr_repositories" {
  description = "Images built by sample-dbx-repo (.github/workflows/eks-image.yml)."
  type        = list(string)
  default     = ["crms/unity-catalog-manager"]
}

variable "push_refs" {
  description = "Branches of sample-dbx-repo allowed to push images."
  type        = list(string)
  default     = ["main"]
}
