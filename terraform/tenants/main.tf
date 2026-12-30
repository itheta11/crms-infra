# RECONSTRUCTED: this file is in the explorer tree but its content was not photographed.
# It holds the data sources and locals that the photographed files (roles.tf, versions.tf, outputs.tf) use.

data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

data "aws_eks_cluster" "this" {
  name = var.cluster_name
}

# External Secrets Operator's role: terraform/platform (pod-identity.tf) creates it as "<cluster>-external-secrets-<suffix>".
data "aws_iam_roles" "external_secrets" {
  name_regex = "^${var.cluster_name}-external-secrets-[0-9]+$"

  lifecycle {
    postcondition {
      condition     = length(self.arns) == 1
      error_message = "Expected exactly one ${var.cluster_name}-external-secrets-* role: apply terraform/platform first."
    }
  }
}

locals {
  account_id = data.aws_caller_identity.current.account_id
  partition  = data.aws_partition.current.partition

  # <tenant> => the parsed tenant.yaml
  tenants = {
    for f in fileset("${path.module}/${var.tenants_dir}", "*/tenant.yaml") :
    dirname(f) => yamldecode(file("${path.module}/${var.tenants_dir}/${f}"))
  }

  tenant_role_name_prefix = "${var.cluster_name}-tenant-"

  # IRSA (Windows tenants)
  oidc_provider     = replace(data.aws_eks_cluster.this.identity[0].oidc[0].issuer, "https://", "")
  oidc_provider_arn = "arn:${local.partition}:iam::${local.account_id}:oidc-provider/${local.oidc_provider}"

  eso_role_arns = tolist(data.aws_iam_roles.external_secrets.arns)

  tags = merge({
    Project     = "crms-infra"
    Environment = var.environment
    Cluster     = var.cluster_name
    ManagedBy   = "terraform"
    Repository  = "crms-infra"
  }, var.tags)
}
