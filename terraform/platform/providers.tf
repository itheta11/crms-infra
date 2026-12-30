provider "aws" {
  profile = var.aws_profile
  region  = var.region

  # One stamp per cluster (docs/regions.md): envs/<cluster>.tfvars names its account, and any other is refused.
  allowed_account_ids = [var.account_id]

  # AWS@corporate governance writes these tags and an SCP denies anyone else from
  # creating or deleting them: never manage them from Terraform.
  ignore_tags {
    keys = ["business_pbs_reference", "platform_operating_environment"]
  }

  default_tags {
    tags = local.tags
  }
}

# The cluster API endpoint is private. These providers are only used for the
# one-time GitOps bootstrap (Argo CD + cluster secret + root app) and require
# network reachability to the routable subnets (corporate network / VPN).
provider "helm" {
  kubernetes = {
    host                   = module.eks.cluster_endpoint
    cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
    exec = {
      api_version = "client.authentication.k8s.io/v1beta1"
      command     = "aws"
      args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region, "--profile", var.aws_profile]
    }
  }
}

provider "kubernetes" {
  host                   = module.eks.cluster_endpoint
  cluster_ca_certificate = base64decode(module.eks.cluster_certificate_authority_data)
  exec {
    api_version = "client.authentication.k8s.io/v1beta1"
    command     = "aws"
    args        = ["eks", "get-token", "--cluster-name", module.eks.cluster_name, "--region", var.region, "--profile", var.aws_profile]
  }
}
