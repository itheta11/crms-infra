# RECONSTRUCTED: this file is in the explorer tree but its content was not photographed.
# Written from docs/operations.md (Hosting spaces) and the preconditions in roles.tf. The three sizes are a guess.

variable "hosting_controller_tenant" {
  description = "Tenant that runs the Hosting controller."
  type        = string
  default     = "hosting"
}

locals {
  hosting_spaces = { for k, t in local.tenants : k => t if try(t.hosting, false) == true }

  hosting_sizes = {
    S = { "requests.cpu" = "1", "requests.memory" = "2Gi", "limits.memory" = "4Gi", "pods" = "10" }
    M = { "requests.cpu" = "2", "requests.memory" = "4Gi", "limits.memory" = "8Gi", "pods" = "20" }
    L = { "requests.cpu" = "4", "requests.memory" = "8Gi", "limits.memory" = "16Gi", "pods" = "30" }
  }

  # space => S | M | L, null when the quota is not exactly one size
  hosting_space_size = {
    for k, t in local.hosting_spaces : k => one([
      for size, quota in local.hosting_sizes : size
      if alltrue([for key, value in quota : tostring(try(t.resources.quota[key], "")) == value])
    ])
  }
}

# Write-only secrets and image lookups for the spaces that exist. No space (or no controller tenant) = no policy.
data "aws_iam_policy_document" "hosting_controller" {
  count = length(local.hosting_spaces) > 0 && contains(keys(local.tenants), var.hosting_controller_tenant) ? 1 : 0

  statement {
    sid     = "WriteSpaceSecrets"
    actions = ["secretsmanager:CreateSecret", "secretsmanager:PutSecretValue", "secretsmanager:TagResource"]
    resources = [
      for k in keys(local.hosting_spaces) :
      "arn:${local.partition}:secretsmanager:${var.region}:${local.account_id}:secret:${var.cluster_name}/${k}/*"
    ]
  }
  statement {
    sid     = "DescribeSpaceImages"
    actions = ["ecr:DescribeImages"]
    resources = [
      for k in keys(local.hosting_spaces) :
      "arn:${local.partition}:ecr:${var.region}:${local.account_id}:repository/tenants/${k}"
    ]
  }
}

resource "aws_iam_role_policy" "hosting_controller" {
  count  = length(data.aws_iam_policy_document.hosting_controller)
  name   = "hosting-controller"
  role   = aws_iam_role.tenant[var.hosting_controller_tenant].id
  policy = data.aws_iam_policy_document.hosting_controller[0].json
}
