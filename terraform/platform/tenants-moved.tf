################################################################################
# RECONSTRUCTED: original lines 2-3 were not photographed.
# WP-17: the per-tenant AWS resources moved to terraform/tenants. These blocks drop them from THIS
# state without destroying them; terraform/tenants imported them (imports.tf, deleted 20 Dec 2026).
#
# Still here: Windows dedicated-node security groups (security-groups.tf, rare, manual) and the
# ESO role that may assume <cluster>-tenant-* (pod-identity.tf).
# Keep these blocks until every environment has run the migration; then delete this file.
################################################################################

removed {
  from = aws_iam_role.tenant
  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_iam_role_policy.tenant_secrets
  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_iam_role_policy_attachment.tenant_extra
  lifecycle {
    destroy = false
  }
}

removed {
  from = aws_eks_pod_identity_association.tenant
  lifecycle {
    destroy = false
  }
}
