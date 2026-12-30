# Account 000000000000 (placeholder: set to your AWS account) - landing-zone "platform-VPC"
aws_profile        = "default"
account_id         = "000000000000" # the provider refuses any other account
region             = "us-east-1"
availability_zones = ["us-east-1a", "us-east-1b"] # node + ALB subnets (checked against the subnets)
environment        = "poc"
cluster_name       = "crms-eks-poc"
kubernetes_version = "1.37"


vpc_id = "vpc-00000000000000002"

# Replace with your routable CIDRs (4x /26 for control plane and ALB subnets, egress via your TGW).
# Control plane ENIs may use several subnets per AZ.
control_plane_subnet_ids = [
  "subnet-00000000000000003", # 1a platform-private-subnet-1
  "subnet-00000000000000004", # 1b platform-private-subnet-2
  "subnet-00000000000000005", # 1a platform-private-extend-1-subnet-1
  "subnet-00000000000000006", # 1b platform-private-extend-1-subnet-2
]
# An ALB accepts only ONE subnet per AZ.
load_balancer_subnet_ids = [
  "subnet-00000000000000005", # 1a platform-private-extend-1-subnet-1
  "subnet-00000000000000006", # 1b platform-private-extend-1-subnet-2
]

# Non-routable node CIDR (egress via private NAT -> TGW).
# Nodes ONLY in 1a/1b: the internal ALB can only live in 1a/1b (routable subnets
# exist there only) and an ALB does not send traffic to IP targets in AZs it is not
# in (Target.NotInUse -> 503). Do not add 1c-1f unless the ALB gets subnets there.
node_subnet_ids = [
  "subnet-00000000000000007", # 1a /20 platform-non-routable-subnet-az-1
  "subnet-00000000000000008", # 1b /20 platform-non-routable-subnet-az-2
]
system_node_subnet_ids = [
  "subnet-00000000000000007", # 1a
  "subnet-00000000000000008", # 1b
]

corporate_cidrs = ["10.0.0.0/8"]

# Subnet group of the Aurora catalogue-audit cluster (terraform/data/catalogue-audit). Pods reach TCP 5432 there ONLY
# when their tenant.yaml sets network.allowDatabaseEgress: true.
database_cidrs = [
  "10.0.0.0/26",  # subnet-00000000000000003 1a platform-private-subnet-1
  "10.0.0.64/26", # subnet-00000000000000004 1b platform-private-subnet-2
]

# EKS API is also exposed publicly, ONLY to known corporate egress IPs (IAM auth still required).
# Replace with your own egress CIDRs, or set endpoint_public_access = false.
endpoint_public_access = true
endpoint_public_access_cidrs = [
  "203.0.113.10/32", # example egress IP (TEST-NET-3, replace)
]

# SSO roles: EKS access entries need the FULL ARN incl. /aws-reserved/sso.amazonaws.com/ path
platform_admin_role_arns = [
  "arn:aws:iam::000000000000:role/aws-reserved/sso.amazonaws.com/AWSReservedSSO_EXAMPLE_PermissionSet_0000000000000002",
]

# Private DNS: Route53 PRIVATE zones + inbound resolver endpoint; your DNS forwarder
# (for example InfoBlox) forwards both zones to the IPs below.
#   example.internal          -> applications (path based example.internal/<app>)
#   platform.example.internal -> platform UIs (argocd., grafana.) - not on the apps certificate
parent_domain                     = "example.internal"
platform_domain                   = "platform.example.internal"
private_dns_zone_name             = "platform.example.internal" # existing zone, do not rename (would recreate it)
additional_private_dns_zone_names = ["example.internal"]
dns_inbound_endpoint_ips = {
  "subnet-00000000000000003" = "10.0.0.53"  # 1a platform-private-subnet-1
  "subnet-00000000000000004" = "10.0.0.117" # 1b platform-private-subnet-2
}
# Shared ALB certificates (SNI). The FIRST one is the listener default.
# Replace with ACM certificate ARNs for example.internal and platform.example.internal.
acm_certificate_arns = [
  "arn:aws:acm:us-east-1:000000000000:certificate/00000000-0000-0000-0000-000000000001", # example.internal (listener default)
  "arn:aws:acm:us-east-1:000000000000:certificate/00000000-0000-0000-0000-000000000002", # platform.example.internal
]

# Off since 2026-11-11 (WP-04): an AWS organisation policy (SCP) denies
# ec2:RunInstances for the Windows node pool, so Windows nodes never start and the
# Karpenter node pool stays Degraded. Turning it on again also needs a Windows
# tenant (the sample-windows tenant was removed in the 3 Dec clean start).
enable_windows = false

# Private repo -> read-only GitHub deploy key stored in Secrets Manager ({"sshPrivateKey": "..."})
gitops_repo_url                     = "git@github.com:your-org/crms-infra.git"
gitops_revision                     = "main"
gitops_repo_credentials_secret_name = "crms-eks-poc/argocd/gitops-repo"

# Private tenant application repos (read-only deploy key per repo)
argocd_app_repositories = {
  sample-app-platform = {
    url                     = "git@github.com:your-org/crms-app-catalogue.git"
    credentials_secret_name = "crms-eks-poc/argocd/repo-sample-app-platform"
  }
  sample-data-store = {
    url                     = "git@github.com:your-org/sample-data-store.git"
    credentials_secret_name = "crms-eks-poc/argocd/repo-sample-data-store"
  }
  sample-users = {
    url                     = "git@github.com:your-org/sample-users.git"
    credentials_secret_name = "crms-eks-poc/argocd/repo-sample-users"
  }
  # sample-dbx-repo: delivered by GitOps instead (gitops/charts/platform-secrets, argocdRepos),
  # so it needs no platform apply. Do not add it here too: both would create Secret repo-sample-dbx-repo.
}
