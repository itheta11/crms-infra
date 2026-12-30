# One-time adoption of the hand-made Aurora cluster (Terraform >= 1.5 import blocks; harmless once in state).
# `terraform plan` must show "N to import, 0 to add, ≤ few to change (tags), 0 to destroy" before apply.

import {
  to = aws_db_subnet_group.this
  id = "sample-catalogue-audit"
}

import {
  to = aws_security_group.this
  id = "sg-0dfc3e02abdebb431"
}

import {
  to = aws_vpc_security_group_ingress_rule.eks_nodes
  id = "sgr-0bed4f7d0b090169d" # today also in apps/sample-app-platform state (removed there with `removed {}`)
}

import {
  to = aws_vpc_security_group_ingress_rule.scorecard[0]
  id = "sgr-074c3e44befea84f9"
}

import {
  to = aws_vpc_security_group_egress_rule.all[0]
  id = "sgr-0cdb68b332be72cde"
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
