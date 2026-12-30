data "aws_partition" "current" {}

data "aws_vpc" "this" {
  id = var.vpc_id
}

data "aws_subnet" "load_balancer" {
  for_each = toset(var.load_balancer_subnet_ids)
  id       = each.value

  lifecycle {
    postcondition {
      condition     = contains(var.availability_zones, self.availability_zone)
      error_message = "Load balancer subnet ${self.id} is in ${self.availability_zone}, which is not in availability_zones."
    }
  }
}

data "aws_subnet" "node" {
  for_each = toset(var.node_subnet_ids)
  id       = each.value

  lifecycle {
    postcondition {
      condition     = contains(var.availability_zones, self.availability_zone)
      error_message = "Node subnet ${self.id} is in ${self.availability_zone}, which is not in availability_zones."
    }
    # The internal ALB only sends traffic to targets in AZs it has a subnet in (Target.NotInUse -> 503).
    postcondition {
      condition = contains([for s in data.aws_subnet.load_balancer : s.availability_zone], self.availability_zone)
      # RECONSTRUCTED: the end of the next line (after "pods there would g") was cut off in the photo
      error_message = "Node subnet ${self.id} is in ${self.availability_zone}, where the ALB has no subnet: pods there would get no traffic."
    }
  }
}

locals {
  # The cluster's account (tfvars). The AWS provider refuses every other account (providers.tf allowed_account_ids).
  account_id = var.account_id
  partition  = data.aws_partition.current.partition

  tags = merge({
    Project     = "crms-infra"
    Environment = var.environment
    Cluster     = var.cluster_name
    ManagedBy   = "terraform"
    Repository  = "crms-infra"
  }, var.tags)

  load_balancer_subnet_cidrs = [for s in data.aws_subnet.load_balancer : s.cidr_block]
  node_subnet_cidrs          = [for s in data.aws_subnet.node : s.cidr_block]

  ##############################################################################
  # Tenants - single source of truth shared with GitOps (gitops/tenants/*/tenant.yaml).
  # The per-tenant AWS resources (IAM role, Pod Identity, viewer access, ECR) live in
  # terraform/tenants since WP-17; here only the Windows dedicated-node SGs use them.
  ##############################################################################
  # tenants_dir: the cluster's own tenants folder when gitops/clusters/<cluster>/values.yaml names one (the same
  # folder its Argo CD tenants ApplicationSet reads), else var.tenants_dir (gitops/tenants).
  tenants_dir = (
    lookup(local.cluster_annotations, "tenants_dir", null) == null
    ? var.tenants_dir
    : "${path.module}/../../${local.cluster_annotations.tenants_dir}"
  )
  tenant_files = fileset(local.tenants_dir, "*/tenant.yaml")
  tenants = {
    for f in local.tenant_files :
    dirname(f) => yamldecode(file("${local.tenants_dir}/${f}"))
  }

  # Windows tenants that require dedicated nodes get their own node security group
  windows_dedicated_tenants = {
    for k, t in local.tenants : k => t
    if var.enable_windows && try(t.os, "linux") == "windows" && try(t.isolation.dedicatedNodes, false)
  }

  # Name prefix of the tenant roles made by terraform/tenants (ESO may assume them; Argo CD metadata).
  tenant_role_name_prefix = "${var.cluster_name}-tenant-"
}

################################################################################
# Per-cluster GitOps settings (regional stamp, docs/regions.md)
#
# gitops/clusters/<cluster>/values.yaml `annotations` become extra annotations on the Argo CD cluster secret
# (argocd.tf); the ApplicationSets in gitops/bootstrap read them with a default, and the default is what
# crms-eks-poc runs. So a cluster without settings (crms-eks-poc) publishes exactly the annotations
# it published before. Only the keys below are accepted; the base annotations cannot be overridden.
################################################################################

locals {
  cluster_values_file = coalesce(var.cluster_values_file, "${path.module}/../../gitops/clusters/${var.cluster_name}/values.yaml")
  cluster_values      = yamldecode(fileexists(local.cluster_values_file) ? file(local.cluster_values_file) : "{}")
  cluster_annotations = { for k, v in merge(try(local.cluster_values.annotations, {})) : k => tostring(v) }

  cluster_annotation_keys = {
    tenants_dir              = "folder of <tenant>/tenant.yaml for this cluster (repo-relative); default gitops/tenants"
    apex_owner               = "tenant that owns <parent_domain> itself; none = path based /<tenant>; default sample-users"
    path_host_label          = "shared host <label>.<parent_domain> for path-based container apps; default sample-signin"
    container_guard_registry = "ECR registry of container-app images (Kyverno container guard); default the chart's"
  }
}
