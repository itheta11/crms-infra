variable "aws_profile" {
  type    = string
  default = null
}

variable "region" {
  type    = string
  default = "us-east-1"
}

variable "environment" {
  type = string
}

variable "owner" {
  description = "Owner tag (e-mail or team DL)."
  type        = string
}

variable "platform_state_bucket" {
  type = string
}

variable "platform_state_key" {
  type = string
}

variable "vpc_id" {
  type = string
}

variable "subnet_ids" {
  description = "DB subnet group. Their CIDRs must equal database_cidrs in terraform/platform (tenant NetworkPolicies)."
  type        = list(string)
}

variable "kms_key_id" {
  description = "KMS key of the cluster storage (ForceNew: never change on a live cluster)."
  type        = string
}

variable "master_user_secret_kms_key_id" {
  description = "KMS key of the RDS-managed master user secret."
  type        = string
}

variable "engine_version" {
  description = "Aurora PostgreSQL version (minor upgrades also happen automatically; keep in sync to avoid drift)."
  type        = string
}

variable "scorecard_security_group_id" {
  description = "Landing-zone ScoreCard Lambda SG that already has 5432 access ('' = remove the rule)."
  type        = string
  default     = ""
}

variable "allow_all_egress" {
  description = "Keep the default allow-all egress rule on the DB SG (RDS never initiates connections)."
  type        = bool
  default     = true
}

variable "min_acu" {
  description = "Serverless v2 minimum. 0 = auto-pause (cheapest; first request after idle waits ~15 s)."
  type        = number
  default     = 0
}

variable "max_acu" {
  type    = number
  default = 2
}

variable "seconds_until_auto_pause" {
  type    = number
  default = 300
}

variable "backup_retention_days" {
  type    = number
  default = 35
}

variable "iam_database_authentication" {
  type    = bool
  default = false
}

variable "cloudwatch_logs_exports" {
  description = "e.g. [\"postgresql\"]."
  type        = list(string)
  default     = []
}

variable "performance_insights" {
  type    = bool
  default = false
}

variable "reader_instance" {
  description = "Add a reader in us-east-1b (Multi-AZ failover)."
  type        = bool
  default     = false
}
