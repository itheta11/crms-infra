################################################################################
# AWS resources for sample-data-store.
#
#   * app-ci-sonar.tf: the SonarQube settings for the app repos' SEMS check (secret crms/app-ci/sonar + the OIDC role
#     only the reusable app-security workflow's sonarqube job can assume).
#
# Removed 2026-11-30 (AG-5 step 8, App Factory retired; code at sample-data-store tag factory-final): the ECR
# repository crms/app-factory and the GitHub OIDC push role sample-data-store-ecr-push (factory-eks-image.yml).
################################################################################

data "aws_iam_openid_connect_provider" "github" {
  url = "https://token.actions.githubusercontent.com"
}
