# RECONSTRUCTED: this file is in the explorer tree but its content was not photographed.
# Written from docs/architecture.md section 5: an EKS access entry per tenant.yaml access.viewerRoleArns, with
# AmazonEKSViewPolicy scoped to the tenant's own namespace(s). Changes go through Git.

locals {
  # role ARN => the tenants it may look at (platform admins already have a cluster-admin entry)
  viewers = {
    for arn in distinct(flatten([for k, t in local.tenants : try(t.access.viewerRoleArns, [])])) :
    arn => [for k, t in local.tenants : k if contains(try(t.access.viewerRoleArns, []), arn)]
    if !contains(var.platform_admin_role_arns, arn)
  }
}

resource "aws_eks_access_entry" "viewer" {
  for_each      = local.viewers
  cluster_name  = data.aws_eks_cluster.this.name
  principal_arn = each.key
  type          = "STANDARD" # the only type scripts/tenant-plan-guard.py accepts
}

resource "aws_eks_access_policy_association" "viewer" {
  for_each      = local.viewers
  cluster_name  = data.aws_eks_cluster.this.name
  principal_arn = aws_eks_access_entry.viewer[each.key].principal_arn
  policy_arn    = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSViewPolicy"

  access_scope {
    type       = "namespace"
    namespaces = each.value
  }
}
