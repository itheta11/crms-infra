# RECONSTRUCTED: this file is in the explorer tree but its content was not photographed.
terraform {
  required_version = ">= 1.10"
  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.70"
    }
  }
  # terraform init -backend-config=envs/<env>.backend.hcl
  backend "s3" {}
}

provider "aws" {
  profile = var.aws_profile
  region  = var.region
  # AWS@corporate governance writes these tags and an SCP denies anyone else from
  # creating or deleting them: never manage them from Terraform.
  ignore_tags {
    keys = ["business_pbs_reference", "platform_operating_environment"]
  }

  default_tags {
    tags = {
      Project     = "crms-infra"
      Environment = var.environment
      App         = "tenant-apply"
      ManagedBy   = "terraform"
    }
  }
}
