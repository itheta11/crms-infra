variable "aws_profile" { type = string }
variable "region" { type = string }
variable "environment" { type = string }

variable "github_sub_prefix" {
  # RECONSTRUCTED: the end of the next line (after "oidc/customizatio") was cut off in the photo
  description = "OIDC sub prefix of sample-eks-store (immutable subject: gh api repos/<org>/<repo>/actions/oidc/customization/sub)."
  type        = string
  default     = "repo:your-org@138891857/sample-eks-store@1457597282"
}

variable "tenant_repository_prefix" {
  description = "ECR repositories of container apps (created per tenant by terraform/tenants, WP-17)."
  type        = string
  default     = "tenants/"
}

variable "signing_key_alias" {
  description = "KMS alias of the key that signs approved images (Gate 12)."
  type        = string
  default     = "sample-eks-store-approve"
}
