################################################################################
# Aurora PostgreSQL `sample-catalogue-audit` — shared database of the CRMS app catalogue.
#
#   database         user / secret                             used by (EKS tenant)
#   catalogue_audit  RDS-managed master (Data API)             GitHub Actions audit-append (governance mesh)
#   sample-store     crms-eks-poc/sample-store/postgres        sample-store     (launch counts)
#   (app_factory: App Factory removed 30 Nov 2026 (AG-5); database + role dropped by hand 1 Dec 2026, never in Terraform)
#
# Created by hand with the AWS CLI (Oct 2026); ADOPTED here with `import` blocks. The values below are the live
# values, so the first apply changes nothing but two tags (ManagedBy, Repository). Improvements are variables
# (see envs/poc.tfvars) so each one is a deliberate, reviewed change.
#
# Network (defence in depth):
#   1. Security group: TCP 5432 only from the EKS Linux node SG (+ the landing-zone ScoreCard Lambda).
#      With the VPC CNI, pods share the node SG, so this alone admits EVERY pod -> layer 2.
#   2. Tenant NetworkPolicies (gitops/charts/tenant): TCP 5432 to var.database_cidrs (platform tfvars) is carved
#      out of every tenant's external egress; only tenants with network.allowDatabaseEgress (sample-store) get it
#      back. Windows pods use their own node SG, which is not admitted at all.
#   3. Per-tenant database users; passwords only in that tenant's Secrets Manager path.
#
# Apply order: platform (node SG output) -> this stack -> apps/sample-app-platform (drops its copy of the rule
# from state with a `removed` block, nothing is deleted).
################################################################################

data "terraform_remote_state" "platform" {
  backend = "s3"
  config = {
    bucket  = var.platform_state_bucket
    key     = var.platform_state_key
    region  = var.region
    profile = var.aws_profile
  }
}

locals {
  name = "sample-catalogue-audit"
  tags = {
    # RECONSTRUCTED: original lines 38-40 were not photographed (Project is named in versions.tf)
    Project     = "crms-app-catalogue"
    Environment = var.environment
    Owner       = var.owner
  }
}

# ----------------------------------------------------------------- network
resource "aws_db_subnet_group" "this" {
  name        = local.name
  description = "CRMS catalogue audit log (private, Data API only)" # live value; renaming forces replacement
  subnet_ids  = var.subnet_ids
  tags        = local.tags
}

resource "aws_security_group" "this" {
  name        = local.name
  description = "CRMS audit DB - no inbound; accessed via RDS Data API only" # live value (ForceNew); see README
  vpc_id      = var.vpc_id
  tags        = { Name = local.name, Project = local.tags.Project }
}

resource "aws_vpc_security_group_ingress_rule" "eks_nodes" {
  security_group_id            = aws_security_group.this.id
  referenced_security_group_id = data.terraform_remote_state.platform.outputs.node_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
  description                  = "PostgreSQL from EKS crms-eks-poc nodes/pods (sample-store tenant)" # live value
}

# Landing-zone compliance scanner (SG `scorecard_lambdaSG`, tag DCRScoreCard=True) — not ours; kept as found.
resource "aws_vpc_security_group_ingress_rule" "scorecard" {
  count                        = var.scorecard_security_group_id == "" ? 0 : 1
  security_group_id            = aws_security_group.this.id
  referenced_security_group_id = var.scorecard_security_group_id
  ip_protocol                  = "tcp"
  from_port                    = 5432
  to_port                      = 5432
}

# RDS never initiates connections; kept as found until var.allow_all_egress is set to false.
resource "aws_vpc_security_group_egress_rule" "all" {
  count             = var.allow_all_egress ? 1 : 0
  security_group_id = aws_security_group.this.id
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

# ----------------------------------------------------------------- cluster
resource "aws_rds_cluster" "this" {
  cluster_identifier       = local.name
  engine                   = "aurora-postgresql"
  engine_mode              = "provisioned"
  engine_version           = var.engine_version
  engine_lifecycle_support = "open-source-rds-extended-support"
  database_name            = "catalogue_audit"
  master_username          = "audit_admin"

  manage_master_user_password   = true # password lives in the RDS-managed secret, never in state
  master_user_secret_kms_key_id = var.master_user_secret_kms_key_id

  db_subnet_group_name            = aws_db_subnet_group.this.name
  vpc_security_group_ids          = [aws_security_group.this.id]
  db_cluster_parameter_group_name = "default.aurora-postgresql17"
  port                            = 5432

  storage_encrypted = true
  kms_key_id        = var.kms_key_id

  enable_http_endpoint                = true # RDS Data API: the governance mesh writes the audit log through it
  iam_database_authentication_enabled = var.iam_database_authentication
  enabled_cloudwatch_logs_exports     = var.cloudwatch_logs_exports

  # RECONSTRUCTED: the next line (original 111) was not readable
  backup_retention_period      = var.backup_retention_days
  preferred_backup_window      = "09:52-10:22"
  preferred_maintenance_window = "mon:08:17-mon:08:47"
  copy_tags_to_snapshot        = true
  deletion_protection          = true
  skip_final_snapshot          = false
  final_snapshot_identifier    = "${local.name}-final"
  apply_immediately            = false

  serverlessv2_scaling_configuration {
    min_capacity             = var.min_acu
    max_capacity             = var.max_acu
    seconds_until_auto_pause = var.min_acu == 0 ? var.seconds_until_auto_pause : null
  }

  tags = local.tags

  lifecycle {
    prevent_destroy = true
    # AWS reports 3 AZs for a 2-subnet cluster. The master password is RDS-managed already: import does not read
    # these two back, and re-sending them would be a ModifyDBCluster on the secret — never needed.
    ignore_changes = [availability_zones, master_password, manage_master_user_password, master_user_secret_kms_key_id]
  }
}

resource "aws_rds_cluster_instance" "writer" {
  identifier                   = "${local.name}-1"
  cluster_identifier           = aws_rds_cluster.this.id
  instance_class               = "db.serverless"
  engine                       = aws_rds_cluster.this.engine
  engine_version               = aws_rds_cluster.this.engine_version
  db_parameter_group_name      = "default.aurora-postgresql17"
  availability_zone            = "us-east-1a"
  publicly_accessible          = false
  auto_minor_version_upgrade   = true
  ca_cert_identifier           = "rds-ca-rsa2048-g1"
  preferred_maintenance_window = "wed:03:57-wed:04:27"
  performance_insights_enabled = var.performance_insights
  monitoring_interval          = 0
  promotion_tier               = 1
  apply_immediately            = false
  tags                         = { Project = local.tags.Project }

  lifecycle {
    prevent_destroy = true
  }
}

# Optional reader in the other AZ (failover target). Off today: single writer in us-east-1a.
resource "aws_rds_cluster_instance" "reader" {
  count                        = var.reader_instance ? 1 : 0
  identifier                   = "${local.name}-2"
  cluster_identifier           = aws_rds_cluster.this.id
  instance_class               = "db.serverless"
  engine                       = aws_rds_cluster.this.engine
  engine_version               = aws_rds_cluster.this.engine_version
  db_parameter_group_name      = "default.aurora-postgresql17"
  availability_zone            = "us-east-1b"
  publicly_accessible          = false
  auto_minor_version_upgrade   = true
  ca_cert_identifier           = "rds-ca-rsa2048-g1"
  performance_insights_enabled = var.performance_insights
  tags                         = local.tags
}

# ------------------------------------------------------------------- wake the cluster (20 Dec 2026)
# Cloudability (CloudabilityRole_OU) stops this Non-PROD cluster at night (CloudTrail StopDBCluster 10, 12, 16 Dec) and
# nothing starts it again: the App Store's telemetry-sync failed from 18 Dec. The job (tenant sample-store,
# crms-app-catalogue server/telemetry_sync.py, STORE_PG_CLUSTER_ID) starts it when it finds it `stopped`.
# Only these two actions, only on this cluster. Attached to the tenant role via gitops/tenants/sample-store/tenant.yaml
# (apply this stack FIRST: tenant-apply attaches by ARN).
resource "aws_iam_policy" "start" {
  name        = "sample-catalogue-audit-start"
  description = "Look up and start the Aurora cluster sample-catalogue-audit after the cost tool stopped it (tenant sample-store)"
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["rds:DescribeDBClusters", "rds:StartDBCluster"]
      Resource = aws_rds_cluster.this.arn
    }]
  })
}
