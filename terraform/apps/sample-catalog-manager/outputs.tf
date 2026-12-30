output "ecr_repository_urls" {
  value = { for k, r in aws_ecr_repository.app : k => r.repository_url }
}
output "ecr_push_role_arn" {
  description = "sample-dbx-repo repo variable EKS_ECR_PUSH_ROLE_ARN"
  value       = aws_iam_role.ecr_push.arn
}
