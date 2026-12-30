################################################################################
# General
################################################################################
# RECONSTRUCTED: some descriptions below were cut off at the right edge of the photos; the filled-in ends follow
# "so a cluster's", "Every load balancer and node subnet", "the Secrets Manager prefi", "<cluster_name>/values",
# "once the corporate ne", "TCP 5432 to these", "granted cluster-admin th", "the cluster's zone", "external-dns manage it.",
# "endpoint (one I", "Registered in I", "same VPC: its z", "for host based r", "\"password\":", "= Secrets", "no cluster dimensi",
# "reads its public half", "for <cluster>-k". Texts only: no type, default or condition was cut off.

variable "aws_profile" {
  description = "AWS CLI profile used by Terraform and by the kube exec plugin."
  type        = string
  default     = "default"
}

variable "region" {
  description = "AWS region (clusters.yaml `region`)."
  type        = string
  default     = "us-east-1"
}

variable "account_id" {
  description = "AWS account of this cluster (clusters.yaml `account`). The AWS provider refuses every other account, so a cluster's tfvars cannot be applied to the wrong one."
  type        = string

  validation {
    condition     = can(regex("^[0-9]{12}$", var.account_id))
    error_message = "account_id must be the 12-digit AWS account id."
  }
}

variable "availability_zones" {
  description = "Availability zones the cluster uses (clusters.yaml `stamp.availability_zones`). Every load balancer and node subnet must be in one of them."
  type        = list(string)

  validation {
    condition     = length(var.availability_zones) >= 2
    error_message = "availability_zones: at least two zones (e.g. us-east-1a, us-east-1b)."
  }
}

variable "environment" {
  description = "Environment name (poc, dev, prod...). Used in names and as Argo CD cluster label."
  type        = string
}

variable "cluster_name" {
  description = "EKS cluster name = the cluster id in clusters.yaml (crms-eks-poc, ...). Every AWS name, the Secrets Manager prefix and the GitOps folder start from it."
  type        = string

  validation {
    condition     = can(regex("^[a-z][a-z0-9-]{1,40}$", var.cluster_name))
    error_message = "cluster_name: lowercase letters, digits and '-', 2-41 characters (clusters.yaml id)."
  }
}

variable "cluster_values_file" {
  description = "Per-cluster GitOps settings (YAML with `cluster` and `annotations`). null = gitops/clusters/<cluster_name>/values.yaml."
  type        = string
  default     = null
}

variable "kubernetes_version" {
  description = "EKS Kubernetes minor version. Keep on STANDARD support (no extended-support surcharge)."
  type        = string
  default     = "1.37"
}

variable "tags" {
  description = "Additional tags applied to every resource."
  type        = map(string)
  default     = {}
}

################################################################################
# Network (landing-zone provided VPC - we never modify it)
################################################################################

variable "vpc_id" {
  description = "Landing-zone VPC id."
  type        = string
}

variable "control_plane_subnet_ids" {
  description = "ROUTABLE subnets for the EKS control-plane ENIs (reachable from the corporate network for kubectl)."
  type        = list(string)
}

variable "load_balancer_subnet_ids" {
  description = "ROUTABLE subnets for internal ALBs (reachable from the corporate network)."
  type        = list(string)
}

variable "node_subnet_ids" {
  description = "NON-ROUTABLE subnets for worker nodes and pods (large CIDR, egress via private NAT -> TGW)."
  type        = list(string)
}

variable "system_node_subnet_ids" {
  description = "Subset of node_subnet_ids used by the system managed node group."
  type        = list(string)

  validation {
    condition     = alltrue([for s in var.system_node_subnet_ids : contains(var.node_subnet_ids, s)])
    error_message = "system_node_subnet_ids must be a subset of node_subnet_ids."
  }
}

variable "endpoint_public_access" {
  description = "TEMPORARY: expose the EKS API publicly (restricted to endpoint_public_access_cidrs). Disable once the corporate network has a route to the VPC."
  type        = bool
  default     = false
}

variable "endpoint_public_access_cidrs" {
  description = "CIDRs allowed to reach the public EKS API endpoint (only when endpoint_public_access = true)."
  type        = list(string)
  default     = []

  validation {
    condition     = !contains(var.endpoint_public_access_cidrs, "0.0.0.0/0")
    error_message = "Do not open the EKS API to 0.0.0.0/0."
  }
}

variable "database_cidrs" {
  description = "Subnets of the shared databases (Aurora sample-catalogue-audit). Tenant NetworkPolicies carve TCP 5432 to these CIDRs out of external egress unless network.allowDatabaseEgress is true."
  type        = list(string)
  default     = []
}

variable "corporate_cidrs" {
  description = "Corporate CIDRs allowed to reach the private API endpoint and the internal ALB."
  type        = list(string)
  default     = ["10.0.0.0/8"]
}

################################################################################
# Access
################################################################################

variable "platform_admin_role_arns" {
  description = "IAM role ARNs (FULL ARN incl. path, e.g. SSO roles under /aws-reserved/sso.amazonaws.com/) granted cluster-admin through EKS access entries."
  type        = list(string)
}

################################################################################
# System node group (runs Karpenter, CoreDNS, Argo CD and other critical controllers)
################################################################################

variable "system_node_instance_types" {
  type    = list(string)
  default = ["m7i.xlarge", "m6i.xlarge"]
}

variable "system_node_min_size" {
  type    = number
  default = 2
}

variable "system_node_max_size" {
  type    = number
  default = 4
}

variable "system_node_desired_size" {
  type    = number
  default = 2
}

################################################################################
# Ingress / DNS
################################################################################

variable "parent_domain" {
  description = "Parent domain. Apps are exposed as <tenant>.<domain> (host based) or <domain>/<tenant> (path based)."
  type        = string
}

variable "platform_domain" {
  description = "Domain for the platform UIs (argocd.<d>, grafana.<d>). Defaults to parent_domain. Must be one of the cluster's zones."
  type        = string
  default     = null
}

variable "route53_zone_id" {
  description = "Existing Route53 hosted zone for parent_domain (only used when private_dns_zone_name is null)."
  type        = string
  default     = null
}

variable "private_dns_zone_name" {
  description = "Create a Route53 PRIVATE hosted zone with this name (+ inbound resolver endpoint) and let external-dns manage it. Use null to use route53_zone_id instead."
  type        = string
  default     = null
}

variable "additional_private_dns_zone_names" {
  description = "Extra Route53 PRIVATE hosted zones associated with the VPC and served by the same inbound resolver endpoint (one InfoBlox forward zone each)."
  type        = list(string)
  default     = []
}

variable "dns_inbound_endpoint_ips" {
  description = "Fixed IPs for the Route53 inbound resolver endpoint, map of ROUTABLE subnet id => IP (min. 2 AZs). Registered in InfoBlox: never change them."
  type        = map(string)
  default     = {}
}

variable "create_dns_inbound_endpoint" {
  description = "Create the Route53 inbound resolver endpoint for the private zones. false = a second cluster in the same VPC: its zones are answered by the existing endpoint."
  type        = bool
  default     = true
}

variable "acm_certificate_arns" {
  description = "ACM certificate ARNs for the shared ALB. First is the default. Must cover the apex and *.<domain> for host based routing."
  type        = list(string)
}

################################################################################
# Windows
################################################################################

variable "enable_windows" {
  description = "Enable Windows node support (VPC CNI Windows IPAM, Windows node role, Windows node security group)."
  type        = bool
  default     = true
}

################################################################################
# GitOps
################################################################################

variable "gitops_repo_url" {
  description = "Git URL of THIS repository (Argo CD source of truth)."
  type        = string
}

variable "gitops_revision" {
  description = "Git revision Argo CD tracks."
  type        = string
  default     = "main"
}

variable "gitops_repo_credentials_secret_name" {
  description = "Optional Secrets Manager secret name holding Argo CD repo credentials as JSON: {\"username\":\"..\",\"password\":\"..\"} or {\"sshPrivateKey\":\"..\"}."
  type        = string
  default     = null
}

variable "argocd_app_repositories" {
  description = "Additional private Git repos referenced by tenant app.repoURL. Key = short name; credentials_secret_name = Secrets Manager secret with {\"sshPrivateKey\":\"..\"}."
  type = map(object({
    url                     = string
    credentials_secret_name = string
  }))
  default = {}
}

variable "argocd_chart_version" {
  type    = string
  default = "10.11.6"
}

variable "argocd_apps_chart_version" {
  type    = string
  default = "2.0.7"
}

variable "tenants_dir" {
  description = "Directory containing <tenant>/tenant.yaml files (single source of truth for tenant onboarding)."
  type        = string
  default     = "../../gitops/tenants"
}

################################################################################
# Optional: VPC interface endpoints (only needed if the landing zone does not
# provide a route to public AWS endpoints via the TGW egress).
################################################################################

################################################################################
# Observability
################################################################################

variable "enable_log_metric_filters" {
  description = "Create the CloudWatch log metric filters (CRMS/ModelGateway, CRMS/Onboarding). The metrics carry no cluster dimension, so only one cluster per account and region may create them."
  type        = bool
  default     = true
}

################################################################################
# Container guard (WP-25b): the image signing key of sample-eks-store
################################################################################

variable "image_signing_key_region" {
  description = "Region of the KMS key alias/sample-eks-store-approve that signs container-app images (Kyverno reads its public half). null = this cluster's region."
  type        = string
  default     = null
}

variable "image_signing_key_account_id" {
  description = "Account of that KMS key. null = this cluster's account. Another account also needs kms:GetPublicKey for <cluster>-kyverno in the key policy."
  type        = string
  default     = null
}

variable "create_vpc_endpoints" {
  type    = bool
  default = false
}

variable "vpc_endpoint_services" {
  type = list(string)
  default = [
    "ec2", "ecr.api", "ecr.dkr", "sts", "eks", "eks-auth", "sqs", "ssm",
    "logs", "monitoring", "elasticloadbalancing", "kms",
  ]
}
