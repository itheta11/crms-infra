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

  # NOT the usual Project=crms-infra default: the cluster was created with Project=crms-app-catalogue
  # (cost reporting), kept as a resource tag below. These two tags are the only change on the import apply.
  default_tags {
    tags = {
      ManagedBy  = "terraform"
      Repository = "crms-infra"
    }
  }
}
