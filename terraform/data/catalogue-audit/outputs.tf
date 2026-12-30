output "cluster_endpoint" {
  value = aws_rds_cluster.this.endpoint
}

output "cluster_arn" {
  value = aws_rds_cluster.this.arn
}

output "security_group_id" {
  value = aws_security_group.this.id
}

output "master_user_secret_arn" {
  value = try(aws_rds_cluster.this.master_user_secret[0].secret_arn, null)
}

output "start_policy_arn" {
  description = "IAM policy: describe + start this cluster (attached to the sample-store tenant role)"
  value       = aws_iam_policy.start.arn
}
