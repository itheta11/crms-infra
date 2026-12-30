################################################################################
# RECONSTRUCTED: original lines 1-11 (this header) were not photographed.
# Argo CD bootstrap (GitOps Bridge). Terraform installs Argo CD once, writes the cluster's metadata as annotations on
# the "in-cluster" Secret (the ApplicationSets in gitops/bootstrap read them) and creates the root application.
# Everything after that is owned by Argo CD.
################################################################################

locals {
  argocd_namespace = "argocd"

  # Base annotations (every cluster) + the cluster's own settings (locals.tf, gitops/clusters/<cluster>/values.yaml).
  gitops_metadata = merge(local.gitops_metadata_base, local.cluster_annotations)

  gitops_metadata_base = {
    aws_account_id             = local.account_id
    aws_region                 = var.region
    aws_cluster_name           = module.eks.cluster_name
    aws_vpc_id                 = var.vpc_id
    environment                = var.environment
    gitops_repo_url            = var.gitops_repo_url
    gitops_revision            = var.gitops_revision
    parent_domain              = var.parent_domain
    route53_zone_id            = local.route53_zone_id
    platform_domain            = local.platform_domain
    platform_route53_zone_id   = local.platform_route53_zone_id
    acm_certificate_arns       = join(",", var.acm_certificate_arns)
    corporate_cidrs            = join(",", var.corporate_cidrs)
    database_cidrs             = join(",", var.database_cidrs)
    load_balancer_subnet_ids   = join(",", var.load_balancer_subnet_ids)
    load_balancer_subnet_cidrs = join(",", local.load_balancer_subnet_cidrs)
    node_subnet_ids            = join(",", var.node_subnet_ids)
    node_subnet_cidrs          = join(",", local.node_subnet_cidrs)
    karpenter_node_role_linux  = module.karpenter.node_iam_role_name
    # Never empty: the kubernetes provider drops empty annotations, and the tenants/karpenter
    # ApplicationSets read this key with missingkey=error (a missing key stops every tenant app).
    karpenter_node_role_windows  = var.enable_windows ? aws_iam_role.karpenter_windows_node[0].name : "windows-disabled"
    karpenter_interruption_queue = module.karpenter.queue_name
    platform_secrets_role_arn    = aws_iam_role.platform_secrets.arn
    tenant_role_arn_prefix       = "arn:${local.partition}:iam::${local.account_id}:role/${local.tenant_role_name_prefix}"
    windows_enabled              = tostring(var.enable_windows)
  }
}

resource "kubernetes_namespace_v1" "argocd" {
  metadata {
    name = local.argocd_namespace
    labels = {
      "pod-security.kubernetes.io/enforce" = "baseline"
      "crms.io/gateway-access"             = "true"
    }
  }

  depends_on = [module.eks]
}

resource "helm_release" "argocd" {
  name       = "argocd"
  namespace  = kubernetes_namespace_v1.argocd.metadata[0].name
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argo-cd"
  version    = var.argocd_chart_version

  # SAME values file Argo CD uses to manage itself afterwards.
  values = [file("${path.module}/../../gitops/platform/argocd/values.yaml")]

  wait    = true
  timeout = 900

  # Bootstrap only: from here on Argo CD owns its own release (gitops/bootstrap/argocd.yaml).
  lifecycle {
    ignore_changes = all
  }

  depends_on = [module.eks]
}

resource "kubernetes_secret_v1" "argocd_cluster" {
  metadata {
    name      = "in-cluster"
    namespace = kubernetes_namespace_v1.argocd.metadata[0].name
    labels = {
      "argocd.argoproj.io/secret-type" = "cluster"
      "crms.io/environment"            = var.environment
      "crms.io/windows"                = tostring(var.enable_windows)
    }
    annotations = local.gitops_metadata
  }

  # RECONSTRUCTED: the ends of the three error messages were cut off in the photo.
  lifecycle {
    precondition {
      condition     = try(local.cluster_values.cluster, var.cluster_name) == var.cluster_name
      error_message = "${local.cluster_values_file} is for cluster ${try(local.cluster_values.cluster, "?")}, not ${var.cluster_name}."
    }
    precondition {
      condition     = length(setsubtract(keys(local.cluster_annotations), keys(local.cluster_annotation_keys))) == 0
      error_message = "${local.cluster_values_file}: unknown annotations ${join(", ", setsubtract(keys(local.cluster_annotations), keys(local.cluster_annotation_keys)))}."
    }
    precondition {
      condition     = alltrue([for v in values(local.cluster_annotations) : v != ""])
      error_message = "${local.cluster_values_file}: an annotation cannot be empty (the kubernetes provider drops empty annotations)."
    }
  }

  data = {
    name   = module.eks.cluster_name
    server = "https://kubernetes.default.svc"
    config = jsonencode({ tlsClientConfig = { insecure = false } })
  }

  depends_on = [helm_release.argocd]
}

data "aws_secretsmanager_secret_version" "gitops_repo" {
  count     = var.gitops_repo_credentials_secret_name == null ? 0 : 1
  secret_id = var.gitops_repo_credentials_secret_name
}

resource "kubernetes_secret_v1" "gitops_repo" {
  count = var.gitops_repo_credentials_secret_name == null ? 0 : 1

  metadata {
    name      = "gitops-repo"
    namespace = kubernetes_namespace_v1.argocd.metadata[0].name
    labels = {
      "argocd.argoproj.io/secret-type" = "repository"
    }
  }

  data = merge(
    { type = "git", url = var.gitops_repo_url },
    jsondecode(data.aws_secretsmanager_secret_version.gitops_repo[0].secret_string),
  )

  depends_on = [helm_release.argocd]
}

resource "helm_release" "argocd_root" {
  name       = "argocd-root"
  namespace  = kubernetes_namespace_v1.argocd.metadata[0].name
  repository = "https://argoproj.github.io/argo-helm"
  chart      = "argocd-apps"
  version    = var.argocd_apps_chart_version

  values = [yamlencode({
    applications = {
      root = {
        namespace  = local.argocd_namespace
        project    = "default"
        finalizers = ["resources-finalizer.argocd.argoproj.io"]
        source = {
          repoURL        = var.gitops_repo_url
          targetRevision = var.gitops_revision
          path           = "gitops/bootstrap"
          directory      = { recurse = true }
        }
        destination = {
          server    = "https://kubernetes.default.svc"
          namespace = local.argocd_namespace
        }
        syncPolicy = {
          automated   = { prune = true, selfHeal = true }
          syncOptions = ["ServerSideApply=true"]
        }
      }
    }
  })]

  depends_on = [kubernetes_secret_v1.argocd_cluster, kubernetes_secret_v1.gitops_repo, kubernetes_secret_v1.app_repos]
}

# ---------------------------------------------------------------------------
# Additional private application repositories (tenant app.repoURL), each with
# its own read-only deploy key in Secrets Manager ({"sshPrivateKey": "..."}).
# ---------------------------------------------------------------------------
data "aws_secretsmanager_secret_version" "app_repos" {
  for_each  = var.argocd_app_repositories
  secret_id = each.value.credentials_secret_name
}

resource "kubernetes_secret_v1" "app_repos" {
  for_each = var.argocd_app_repositories

  metadata {
    name      = "repo-${each.key}"
    namespace = kubernetes_namespace_v1.argocd.metadata[0].name
    labels = {
      "argocd.argoproj.io/secret-type" = "repository"
    }
  }

  data = merge(
    { type = "git", url = each.value.url },
    jsondecode(data.aws_secretsmanager_secret_version.app_repos[each.key].secret_string),
  )

  depends_on = [helm_release.argocd]
}
