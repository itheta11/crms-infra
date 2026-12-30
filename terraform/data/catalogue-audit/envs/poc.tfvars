# RECONSTRUCTED: this file is in the explorer tree but its content was not photographed. Placeholders: replace them.
aws_profile = "default"
region      = "us-east-1"
environment = "poc"
owner       = "crms-platform@example.internal"

platform_state_bucket = "crms-eks-tfstate-000000000000-us-east-1"
platform_state_key    = "platform/poc/terraform.tfstate"

vpc_id     = "vpc-00000000000000002"
subnet_ids = ["subnet-00000000000000003", "subnet-00000000000000004"] # = database_cidrs in terraform/platform

kms_key_id                    = "arn:aws:kms:us-east-1:000000000000:key/00000000-0000-0000-0000-000000000000"
master_user_secret_kms_key_id = "arn:aws:kms:us-east-1:000000000000:key/00000000-0000-0000-0000-000000000000"
engine_version                = "17.4"
