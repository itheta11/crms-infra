output "image_build_role_arn" {
  description = "sample-eks-store repo variable ECR_BUILD_ROLE_ARN"
  value       = aws_iam_role.image_build.arn
}

output "image_read_role_arn" {
  description = "sample-eks-store repo variable ECR_READ_ROLE_ARN"
  value       = aws_iam_role.image_read.arn
}

output "signing_key_arn" {
  description = "sample-eks-store repo variable COSIGN_KMS_KEY_ARN"
  value       = aws_kms_key.approve.arn
}

output "signing_public_key_pem" {
  description = "Infra gitops/charts/platform-config values containerGuard.signature.publicKey (public, not a secret)"
  value       = data.aws_kms_public_key.approve.public_key_pem
}
