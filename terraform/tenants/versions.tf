terraform {
  required_version = ">= 1.10"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.70"
    }
  }

  # terraform init -backend-config=envs/<env>.backend.hcl
  # No profile in the backend file: locally `export AWS_PROFILE=default`; in CI the OIDC role (env credentials).
  backend "s3" {}
}

# AWS ONLY (no helm / kubernetes): this stack must be plannable from a GitHub-hosted runner,
# which cannot reach the EKS API. Everything about the cluster is looked up through the AWS API.
provider "aws" {
  profile = var.aws_profile # null in CI -> environment credentials
  region  = var.region

  # AWS@corporate governance writes these tags and an SCP denies anyone else from
  # creating or deleting them: never manage them from Terraform.
  ignore_tags {
    keys = ["business_pbs_reference", "platform_operating_environment"]
  }

  # Same tags as terraform/platform (the tenant resources were created there; any difference = an update on every role).
  default_tags {
    tags = local.tags
  }
}
