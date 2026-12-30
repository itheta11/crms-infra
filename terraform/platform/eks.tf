################################################################################
# EKS control plane, managed add-ons and the "system" managed node group.
# Everything else (application capacity, Linux + Windows) is provisioned by
# Karpenter and declared in Git (gitops/charts/karpenter-nodepools).
################################################################################

locals {
  system_tolerations = [{
    key      = "CriticalAddonsOnly"
    operator = "Exists"
    effect   = "NoSchedule"
  }]

  # Access entries: platform admins. Tenant read-only viewers (access.viewerRoleArns) live in
  # terraform/tenants/access.tf since WP-17.
  admin_access_entries = {
    for i, arn in var.platform_admin_role_arns : "platform-admin-${i}" => {
      principal_arn = arn
      policy_associations = {
        admin = {
          policy_arn   = "arn:${local.partition}:eks::aws:cluster-access-policy/AmazonEKSClusterAdminPolicy"
          access_scope = { type = "cluster" }
        }
      }
    }
  }
}

module "eks" {
  source  = "terraform-aws-modules/eks/aws"
  version = "~> 21.29"

  name               = var.cluster_name
  kubernetes_version = var.kubernetes_version

  # Private endpoint always on. Public endpoint is a TEMPORARY bootstrap aid
  # (corporate VPN has no route to the VPC yet) - restricted to allow-listed CIDRs.
  endpoint_private_access      = true
  endpoint_public_access       = var.endpoint_public_access
  endpoint_public_access_cidrs = var.endpoint_public_access_cidrs

  vpc_id                   = var.vpc_id
  control_plane_subnet_ids = var.control_plane_subnet_ids # routable -> kubectl from corp network
  subnet_ids               = var.node_subnet_ids          # non-routable -> nodes & pods

  # Never pay for extended support by accident; upgrades are a planned activity.
  upgrade_policy      = { support_type = "STANDARD" }
  zonal_shift_config  = { enabled = true }
  deletion_protection = true

  enabled_log_types                      = ["api", "audit", "authenticator", "controllerManager", "scheduler"]
  cloudwatch_log_group_retention_in_days = 90

  # Envelope encryption of Kubernetes secrets (module-managed KMS key)
  encryption_config = { resources = ["secrets"] }

  # OIDC provider for IRSA: EKS Pod Identity is NOT supported on Windows nodes,
  # so Windows tenant workloads use IRSA. (SCP allows oidc.eks.* providers.)
  enable_irsa = true

  authentication_mode                      = "API"
  enable_cluster_creator_admin_permissions = false
  access_entries                           = local.admin_access_entries

  security_group_additional_rules = {
    ingress_corporate_https = {
      description = "kubectl / CI from corporate network"
      protocol    = "tcp"
      from_port   = 443
      to_port     = 443
      type        = "ingress"
      cidr_blocks = var.corporate_cidrs
    }
  }

  node_security_group_tags = {
    "karpenter.sh/discovery" = var.cluster_name
    "crms.io/node-sg"        = "linux"
  }

  node_security_group_additional_rules = {
    # Pod-to-pod across Linux nodes on ANY port. Segmentation between tenants is
    # enforced by Kubernetes NetworkPolicies (VPC CNI network policy agent).
    ingress_self_all = {
      description = "Node/pod to node/pod all traffic (NetworkPolicy enforces tenancy)"
      protocol    = "-1"
      from_port   = 0
      to_port     = 0
      type        = "ingress"
      self        = true
    }
    # Admission webhooks (kyverno, external-secrets, karpenter, prometheus-operator, LBC...)
    ingress_cluster_webhooks = {
      description                   = "Control plane to webhooks"
      protocol                      = "tcp"
      from_port                     = 1025
      to_port                       = 65535
      type                          = "ingress"
      source_cluster_security_group = true
    }
  }

  addons = {
    eks-pod-identity-agent = {
      addon_version  = local.addon_versions["eks-pod-identity-agent"]
      before_compute = true
    }
    vpc-cni = {
      addon_version  = local.addon_versions["vpc-cni"]
      before_compute = true
      configuration_values = jsonencode({
        enableNetworkPolicy = "true" # Linux nodes only (AWS limitation) - see docs/architecture.md
        enableWindowsIpam   = var.enable_windows ? "true" : "false"
        env = {
          ENABLE_PREFIX_DELEGATION = "true"
          WARM_PREFIX_TARGET       = "1"
        }
      })
      pod_identity_association = [{
        role_arn        = module.vpc_cni_pod_identity.iam_role_arn
        service_account = "aws-node"
      }]
    }
    kube-proxy = {
      addon_version = local.addon_versions["kube-proxy"]
    }
    coredns = {
      addon_version = local.addon_versions["coredns"]
      configuration_values = jsonencode({
        tolerations  = local.system_tolerations
        nodeSelector = { "crms.io/node-role" = "system" }
        autoScaling  = { enabled = true, minReplicas = 2, maxReplicas = 6 }
        podDisruptionBudget = {
          enabled        = true
          maxUnavailable = 1
        }
        topologySpreadConstraints = [{
          maxSkew           = 1
          topologyKey       = "topology.kubernetes.io/zone"
          whenUnsatisfiable = "ScheduleAnyway"
          labelSelector     = { matchLabels = { "k8s-app" = "kube-dns" } }
        }]
      })
    }
    aws-ebs-csi-driver = {
      addon_version = local.addon_versions["aws-ebs-csi-driver"]
      configuration_values = jsonencode({
        controller = {
          tolerations  = local.system_tolerations
          nodeSelector = { "crms.io/node-role" = "system" }
        }
      })
      pod_identity_association = [{
        role_arn        = module.ebs_csi_pod_identity.iam_role_arn
        service_account = "ebs-csi-controller-sa"
      }]
    }
    metrics-server = {
      addon_version = local.addon_versions["metrics-server"]
      configuration_values = jsonencode({
        tolerations  = local.system_tolerations
        nodeSelector = { "crms.io/node-role" = "system" }
        replicas     = 2
      })
    }
    # Feeds node health signals to Karpenter node repair / MNG auto repair
    eks-node-monitoring-agent = {
      addon_version = local.addon_versions["eks-node-monitoring-agent"]
    }
    # Container Insights + Fluent Bit for BOTH Linux and Windows nodes -> CloudWatch Logs
    amazon-cloudwatch-observability = {
      addon_version = local.addon_versions["amazon-cloudwatch-observability"]
      configuration_values = jsonencode({
        # agents (DaemonSets) run on every node, incl. tainted system/Windows nodes
        tolerations = [{ operator = "Exists" }]
        # the operator and kube-state-metrics have their own (empty by default) tolerations
        manager = {
          tolerations  = local.system_tolerations
          nodeSelector = { "crms.io/node-role" = "system" }
          # v7 default auto-instruments EVERY workload (injects an OTel init container
          # that violates PodSecurity "restricted"). Opt in per workload instead.
          applicationSignals = {
            autoMonitor = { monitorAllServices = false }
          }
        }
        kubeStateMetrics = {
          tolerations  = local.system_tolerations
          nodeSelector = { "crms.io/node-role" = "system" }
        }
        containerLogs = {
          enabled = true
        }
      })
      pod_identity_association = [{
        role_arn        = module.cloudwatch_pod_identity.iam_role_arn
        service_account = "cloudwatch-agent"
      }]
    }
  }

  eks_managed_node_groups = {
    system = {
      name           = "${var.cluster_name}-system"
      ami_type       = "BOTTLEROCKET_x86_64"
      instance_types = var.system_node_instance_types
      capacity_type  = "ON_DEMAND"
      subnet_ids     = var.system_node_subnet_ids

      min_size     = var.system_node_min_size
      max_size     = var.system_node_max_size
      desired_size = var.system_node_desired_size

      # Pick up the latest Bottlerocket release on every apply (scheduled pipeline)
      use_latest_ami_release_version = true
      update_config                  = { max_unavailable = 1 }
      node_repair_config             = { enabled = true }

      metadata_options = {
        http_endpoint               = "enabled"
        http_tokens                 = "required"
        http_put_response_hop_limit = 1 # pods use EKS Pod Identity, not IMDS
      }

      labels = {
        "crms.io/node-role" = "system"
      }
      taints = {
        critical = {
          key    = "CriticalAddonsOnly"
          value  = "true"
          effect = "NO_SCHEDULE"
        }
      }

      iam_role_attach_cni_policy = false # aws-node uses EKS Pod Identity
      iam_role_additional_policies = {
        ssm = "arn:${local.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
      }
    }
  }

  tags = local.tags
}

# EKS managed add-on versions are PINNED (as running on 2026-11-11). Without a pin the module
# resolves "most recent" on every plan, so unrelated applies silently upgrade cluster networking.
# Upgrade deliberately: `aws eks describe-addon-versions --addon-name <name> --kubernetes-version <v>`,
# bump here, plan, apply on its own.
locals {
  addon_versions = {
    eks-pod-identity-agent          = "v1.4.1-eksbuild.3"
    vpc-cni                         = "v1.23.2-eksbuild.12"
    kube-proxy                      = "v1.37.0-eksbuild.39"
    coredns                         = "v1.14.7-eksbuild.35"
    aws-ebs-csi-driver              = "v1.67.2-eksbuild.1"
    metrics-server                  = "v0.9.0-eksbuild.14"
    eks-node-monitoring-agent       = "v1.7.6-eksbuild.1"
    amazon-cloudwatch-observability = "v7.0.1-eksbuild.1"
  }
}
