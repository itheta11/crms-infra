output "ecr_repository_urls" {
  value = { for k, r in aws_ecr_repository.app : k => r.repository_url }
}
output "ecr_push_role_arn" {
  description = "crms-app-catalogue repo variable EKS_ECR_PUSH_ROLE_ARN"
  value       = aws_iam_role.ecr_push.arn
}
output "feed_bucket" {
  value = aws_s3_bucket.feeds.bucket
}
output "feed_publisher_role_arns" {
  description = "Repo variable STORE_FEED_S3_ROLE_ARN in crms-vdi-store / sample-data-store"
  value       = { for k, r in aws_iam_role.publisher : k => r.arn }
}
output "feed_read_policy_arn" {
  description = "gitops/tenants/sample-store/tenant.yaml → aws.managedPolicyArns"
  value       = aws_iam_policy.feed_read.arn
}
