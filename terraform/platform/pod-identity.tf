################################################################################
# EKS Pod Identity roles for platform components.
# (No IRSA / OIDC needed; least-privilege, one role per controller.)
################################################################################

module "vpc_cni_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "~> 2.10"

  name                      = "${var.cluster_name}-vpc-cni"
  attach_aws_vpc_cni_policy = true
  aws_vpc_cni_enable_ipv4   = true

  tags = local.tags
}

module "ebs_csi_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "~> 2.10"

  name                      = "${var.cluster_name}-ebs-csi"
  attach_aws_ebs_csi_policy = true

  tags = local.tags
}

module "cloudwatch_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "~> 2.10"

  name                                       = "${var.cluster_name}-cloudwatch"
  attach_aws_cloudwatch_observability_policy = true

  tags = local.tags
}

module "aws_lb_controller_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "~> 2.10"

  name                            = "${var.cluster_name}-aws-lbc"
  attach_aws_lb_controller_policy = true

  associations = {
    this = {
      cluster_name    = module.eks.cluster_name
      namespace       = "kube-system"
      service_account = "aws-load-balancer-controller"
    }
  }

  tags = local.tags
}

module "external_dns_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "~> 2.10"

  name                       = "${var.cluster_name}-external-dns"
  attach_external_dns_policy = true
  # RECONSTRUCTED: the end of the next line (after "arn:${local.") was cut off in the photo
  external_dns_hosted_zone_arns = [for id in distinct([local.route53_zone_id, local.platform_route53_zone_id]) : "arn:${local.partition}:route53:::hostedzone/${id}"]

  associations = {
    this = {
      cluster_name    = module.eks.cluster_name
      namespace       = "external-dns"
      service_account = "external-dns"
    }
  }

  tags = local.tags
}

# RECONSTRUCTED: original lines 73-75 were not photographed.
# External Secrets Operator: the controller has no secret access of its own. It may only assume
# the tenant roles (<cluster>-tenant-*, terraform/tenants) used by the
# platform-managed SecretStores in each tenant namespace, and the platform
# tools role (platform-secrets.tf) used in `monitoring` / `argocd`.
module "external_secrets_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "~> 2.10"

  name                 = "${var.cluster_name}-external-secrets"
  attach_custom_policy = true
  policy_statements = [{
    sid       = "AssumeTenantRoles"
    actions   = ["sts:AssumeRole", "sts:TagSession"]
    resources = ["arn:${local.partition}:iam::${local.account_id}:role/${local.tenant_role_name_prefix}*"]
    }, {
    sid       = "AssumePlatformSecretsRole"
    actions   = ["sts:AssumeRole", "sts:TagSession"]
    resources = [local.platform_secrets_role_arn]
  }]

  associations = {
    this = {
      cluster_name    = module.eks.cluster_name
      namespace       = "external-secrets"
      service_account = "external-secrets"
    }
  }

  tags = local.tags
}

# WP-25b: Kyverno checks the signature of container-app images (ImageValidatingPolicy crms-container-image-signed).
# It reads only tenants/* (image manifests + the cosign signature next to them) and the PUBLIC half of the signing key
# (alias sample-eks-store-approve, stack terraform/apps/sample-eks-store): GetPublicKey/DescribeKey only — never Sign.
module "kyverno_pod_identity" {
  source  = "terraform-aws-modules/eks-pod-identity/aws"
  version = "~> 2.10"

  name                 = "${var.cluster_name}-kyverno"
  attach_custom_policy = true
  policy_statements = [{
    sid       = "EcrLogin"
    actions   = ["ecr:GetAuthorizationToken"]
    resources = ["*"]
    }, {
    sid       = "ReadTenantImages"
    actions   = ["ecr:BatchGetImage", "ecr:GetDownloadUrlForLayer", "ecr:DescribeImages"]
    resources = ["arn:${local.partition}:ecr:${var.region}:${local.account_id}:repository/tenants/*"]
    }, {
    sid     = "ReadSigningPublicKey"
    actions = ["kms:GetPublicKey", "kms:DescribeKey"]
    # RECONSTRUCTED: the end of the next line (after "coalesce(var.image_signing_key_") was cut off in the photo
    resources = ["arn:${local.partition}:kms:${coalesce(var.image_signing_key_region, var.region)}:${coalesce(var.image_signing_key_account_id, local.account_id)}:key/*"]
    condition = [{
      test     = "ForAnyValue:StringEquals"
      variable = "kms:ResourceAliases"
      values   = ["alias/sample-eks-store-approve"]
    }]
  }]

  associations = {
    this = {
      cluster_name    = module.eks.cluster_name
      namespace       = "kyverno"
      service_account = "kyverno-admission-controller"
    }
  }

  tags = local.tags
}
