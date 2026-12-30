output "tenant_role_arns" {
  description = "Workload + secrets role per tenant (was a terraform/platform output before WP-17)."
  value       = { for k, r in aws_iam_role.tenant : k => r.arn }
}

output "tenant_images" {
  description = "Per tenant with images (pushFrom or builtBy: platform): the repository, and the team push role (pushFrom only)."
  value = {
    for k, r in aws_ecr_repository.tenant : k => {
      repository_url = r.repository_url
      push_role_arn  = try(aws_iam_role.ecr_push[k].arn, null) # null for images.builtBy: platform (sample-eks-store pushes)
    }
  }
}
