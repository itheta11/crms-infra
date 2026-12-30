################################################################################
# Per-tenant AWS resources, driven by gitops/tenants/<name>/tenant.yaml
# (the SAME file Argo CD uses to create the Kubernetes side of the tenant).
#
#   * IAM role  <cluster>-tenant-<name>
#       - assumed by the tenant workload ServiceAccount "workload"
#         (EKS Pod Identity on Linux, IRSA on Windows - Pod Identity is Linux-only)
#       - assumed by External Secrets Operator for the tenant SecretStore
#       - may read Secrets Manager secrets under  <cluster>/<name>/*
#       - may WRITE secrets only under  <cluster>/<name>/<prefix>*  for each aws.writableSecretPrefixes entry
#         (e.g. onboarding: "user-github/" = users' encrypted GitHub sign-ins, one secret per user — WP-09)
#       - plus extra managed policies from tenant.yaml (aws.managedPolicyArns), ONLY from
#         var.tenant_managed_policy_allowlist or var.tenant_managed_policy_exceptions[<name>]
#
# Moved from terraform/platform/tenants.tf in WP-17 (addresses unchanged; imported once, imports.tf deleted 20 Dec 2026).
#
# RECONSTRUCTED: the ends of the long lines in the "tenant" role's preconditions were cut off in the photos: the
# messages after "(3-30 chars", "(lower-case", "a hosting space (hosting: true) cannot set aws.managedPolicyArns or a",
# "cannot be the Hosting controlle", "exactly one size (requests.", "${jsonencode(concat(var.tenant", and the condition
# after "each.key != var.".
################################################################################

data "aws_iam_policy_document" "tenant_trust" {
  for_each = local.tenants

  statement {
    sid     = "EksPodIdentity"
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "Service"
      identifiers = ["pods.eks.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/kubernetes-namespace"
      values   = [each.key]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:RequestTag/eks-cluster-name"
      values   = [var.cluster_name]
    }
  }

  # Windows pods cannot use EKS Pod Identity -> IRSA for Windows tenants
  dynamic "statement" {
    for_each = try(each.value.os, "linux") == "windows" ? [1] : []
    content {
      sid     = "IRSAWindows"
      actions = ["sts:AssumeRoleWithWebIdentity"]
      principals {
        type        = "Federated"
        identifiers = [local.oidc_provider_arn]
      }
      condition {
        test     = "StringEquals"
        variable = "${local.oidc_provider}:sub"
        values   = ["system:serviceaccount:${each.key}:workload"]
      }
      condition {
        test     = "StringEquals"
        variable = "${local.oidc_provider}:aud"
        values   = ["sts.amazonaws.com"]
      }
    }
  }

  statement {
    sid     = "ExternalSecretsOperator"
    actions = ["sts:AssumeRole", "sts:TagSession"]
    principals {
      type        = "AWS"
      identifiers = local.eso_role_arns
    }
  }
}

resource "aws_iam_role" "tenant" {
  for_each = local.tenants

  name                 = "${local.tenant_role_name_prefix}${each.key}"
  description          = "Workload + secrets role for tenant ${each.key} on ${var.cluster_name}"
  assume_role_policy   = data.aws_iam_policy_document.tenant_trust[each.key].json
  max_session_duration = 3600

  # local.tags arrive through the provider default_tags (an import cannot tell them apart).
  tags = {
    "crms.io/tenant" = each.key
    Owner            = try(each.value.owners.email, "unknown")
  }

  lifecycle {
    precondition {
      condition     = try(each.value.tenant, "") == each.key && can(regex("^[a-z][a-z0-9-]{1,28}[a-z0-9]$", each.key))
      error_message = "gitops/tenants/${each.key}/tenant.yaml: 'tenant' must equal the directory name and be a DNS label (3-30 chars)."
    }
    precondition {
      # A writable prefix must be a real sub-path (e.g. "user-github/"), never "" or "*" (= all the tenant's secrets).
      condition = alltrue([
        for p in try(each.value.aws.writableSecretPrefixes, []) : can(regex("^[a-z0-9][a-z0-9-]{1,40}/$", p))
      ])
      error_message = "gitops/tenants/${each.key}/tenant.yaml: aws.writableSecretPrefixes entries must look like 'name/' (lower-case letters, digits, hyphens)."
    }
    precondition {
      # "<x>-ecr-push" would collide with the image push role of tenant <x> (images.tf).
      condition     = !endswith(each.key, "-ecr-push")
      error_message = "gitops/tenants/${each.key}: a tenant name must not end with '-ecr-push'."
    }
    precondition {
      condition = alltrue([
        for a in try(each.value.aws.managedPolicyArns, []) :
        contains(concat(var.tenant_managed_policy_allowlist, lookup(var.tenant_managed_policy_exceptions, each.key, [])), a)
      ])
      error_message = "gitops/tenants/${each.key}/tenant.yaml: aws.managedPolicyArns may only contain ${jsonencode(concat(var.tenant_managed_policy_allowlist, lookup(var.tenant_managed_policy_exceptions, each.key, [])))}."
    }
    precondition {
      condition     = contains(["linux", "windows"], try(each.value.os, "linux"))
      error_message = "gitops/tenants/${each.key}/tenant.yaml: 'os' must be linux or windows."
    }
    # S8 hosting spaces (hosting.tf): no AWS permissions of their own, Linux, quota = one of the sizes S / M / L.
    precondition {
      condition = !contains(keys(local.hosting_spaces), each.key) || (
        length(try(each.value.aws.managedPolicyArns, [])) == 0 && length(try(each.value.aws.writableSecretPrefixes, [])) == 0
      )
      error_message = "gitops/tenants/${each.key}/tenant.yaml: a hosting space (hosting: true) cannot set aws.managedPolicyArns or aws.writableSecretPrefixes."
    }
    precondition {
      condition     = !contains(keys(local.hosting_spaces), each.key) || (try(each.value.os, "linux") == "linux" && each.key != var.hosting_controller_tenant)
      error_message = "gitops/tenants/${each.key}/tenant.yaml: a hosting space must be os: linux and cannot be the Hosting controller's own tenant."
    }
    precondition {
      condition     = !contains(keys(local.hosting_spaces), each.key) || lookup(local.hosting_space_size, each.key, null) != null
      error_message = "gitops/tenants/${each.key}/tenant.yaml: a hosting space's resources.quota must be exactly one size (requests.cpu, requests.memory, limits.memory, pods of S, M or L)."
    }
  }
}

data "aws_iam_policy_document" "tenant_secrets" {
  for_each = local.tenants

  statement {
    sid = "ReadOwnSecrets"
    actions = [
      "secretsmanager:GetSecretValue",
      "secretsmanager:DescribeSecret",
    ]
    resources = ["arn:${local.partition}:secretsmanager:${var.region}:${local.account_id}:secret:${var.cluster_name}/${each.key}/*"]
  }

  statement {
    sid       = "ListSecrets"
    actions   = ["secretsmanager:ListSecrets"]
    resources = ["*"]
  }

  # Opt-in, per tenant.yaml aws.writableSecretPrefixes: the app may create / update / delete its OWN secrets under
  # a narrow prefix (never the bootstrap secrets next to it). Read is already covered by ReadOwnSecrets.
  dynamic "statement" {
    for_each = length(try(each.value.aws.writableSecretPrefixes, [])) > 0 ? [1] : []
    content {
      sid = "WriteOwnSecretsUnderPrefix"
      actions = [
        "secretsmanager:CreateSecret",
        "secretsmanager:PutSecretValue",
        "secretsmanager:DeleteSecret",
        "secretsmanager:TagResource",
      ]
      resources = [
        for p in each.value.aws.writableSecretPrefixes :
        "arn:${local.partition}:secretsmanager:${var.region}:${local.account_id}:secret:${var.cluster_name}/${each.key}/${p}*"
      ]
    }
  }
}

resource "aws_iam_role_policy" "tenant_secrets" {
  for_each = local.tenants
  name     = "secrets"
  role     = aws_iam_role.tenant[each.key].id
  policy   = data.aws_iam_policy_document.tenant_secrets[each.key].json
}

resource "aws_iam_role_policy_attachment" "tenant_extra" {
  for_each = merge([
    for k, t in local.tenants : {
      for arn in try(t.aws.managedPolicyArns, []) : "${k}|${arn}" => { tenant = k, arn = arn }
    }
  ]...)

  role       = aws_iam_role.tenant[each.value.tenant].name
  policy_arn = each.value.arn
}

resource "aws_eks_pod_identity_association" "tenant" {
  for_each = { for k, t in local.tenants : k => t if try(t.os, "linux") == "linux" }

  cluster_name    = data.aws_eks_cluster.this.name
  namespace       = each.key
  service_account = "workload"
  role_arn        = aws_iam_role.tenant[each.key].arn
  # tags: provider default_tags only
}
