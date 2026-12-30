variable "aws_profile" { type = string }
variable "region" { type = string }
variable "environment" { type = string }

variable "platform_state_bucket" {
  description = "S3 bucket holding the platform stack state (for node_security_group_id)."
  type        = string
}
variable "platform_state_key" { type = string }

variable "github_org" {
  type    = string
  default = "your-org"
}

# The org issues IMMUTABLE OIDC subjects (org id / repo id) for repos created after the
# switch; older repos still use names. The trust policies must match what the repo
# actually sends:  gh api repos/<org>/<repo>/actions/oidc/customization/sub
variable "github_sub_prefixes" {
  description = "repo => OIDC sub prefix (before :ref:/:environment:)."
  type        = map(string)
  default = {
    # PLACEHOLDER: replace the numeric GitHub organisation id (000000000) and repo ids.
    "crms-app-catalogue" = "repo:your-org@000000000/crms-app-catalogue@000000003"
    "sample-data-store"  = "repo:your-org@000000000/sample-data-store@000000004"
    "crms-vdi-store"     = "repo:your-org/crms-vdi-store" # legacy name-based subject
  }
}

variable "ecr_repositories" {
  description = "Images built by crms-app-catalogue (eks-images.yml)."
  type        = list(string)
  default     = ["crms/sample-store-web", "crms/onboarding-web", "crms/sample-curator-web"]
}

variable "feed_bucket_name" {
  description = "S3 bucket the App Store reads its catalogue feeds from."
  type        = string
}

variable "feed_publishers" {
  description = "platform => GitHub repo allowed to publish <prefix>/<platform>/* (from its store-publish environment)."
  type        = map(string)
  default = {
    vdi        = "crms-vdi-store"
    databricks = "sample-data-store"
  }
}

variable "feed_prefix" {
  type    = string
  default = "catalogues"
}

# WP-22a: ONE catalogue for both App Stores, built in crms-vdi-store
# (catalogue-publish-all.yml) from both platform catalogues and written to
# <prefix>/all/*. Only this platform's publisher role may write there.
variable "feed_all_publisher" {
  # RECONSTRUCTED: the end of the next line (after "Emp") was cut off in the photo
  description = "Platform key (of feed_publishers) whose publisher role may also write <prefix>/all/* (the merged catalogue). Empty = nobody."
  type        = string
  default     = "vdi"
  validation {
    condition     = var.feed_all_publisher == "" || contains(keys(var.feed_publishers), var.feed_all_publisher)
    error_message = "feed_all_publisher must be empty or a key of feed_publishers."
  }
}
