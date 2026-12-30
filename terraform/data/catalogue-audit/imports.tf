# One-time adoption of the hand-made Aurora cluster (Terraform >= 1.5 import blocks; harmless once in state).
# `terraform plan` must show "N to import, 0 to add, ≤ few to change (tags), 0 to destroy" before apply.

# PLACEHOLDER: the sg-/sgr- ids below are not real. Replace them with the ids of a cluster you adopt, or delete this file.

import {
  to = aws_db_subnet_group.this
  id = "sample-catalogue-audit"
}

import {
  to = aws_security_group.this
  id = "sg-00000000000000001"
}

import {
  to = aws_vpc_security_group_ingress_rule.eks_nodes
  id = "sgr-00000000000000001" # today also in apps/sample-app-platform state (removed there with `removed {}`)
}

import {
  to = aws_vpc_security_group_ingress_rule.scorecard[0]
  id = "sgr-00000000000000002"
}

import {
  to = aws_vpc_security_group_egress_rule.all[0]
  id = "sgr-00000000000000003"
}

import {
  to = aws_rds_cluster.this
  id = "sample-catalogue-audit"
}

import {
  to = aws_rds_cluster_instance.writer
  id = "sample-catalogue-audit-1"
}
# Anything after line 36 of the original was not photographed.
