################################################################################
# Karpenter: controller role (Pod Identity), interruption queue + EventBridge
# rules, and node roles. Linux and Windows nodes need SEPARATE node roles
# because an IAM role can only have one EKS access entry type
# (EC2_LINUX vs EC2_WINDOWS).
################################################################################

module "karpenter" {
  source  = "terraform-aws-modules/eks/aws//modules/karpenter"
  version = "~> 21.29"

  cluster_name = module.eks.cluster_name

  # Controller
  iam_role_name                   = "${var.cluster_name}-karpenter-controller"
  iam_role_use_name_prefix        = false
  create_pod_identity_association = true
  namespace                       = "kube-system"
  service_account                 = "karpenter"

  # NOTE: the Windows node-role iam:PassRole statement lives in a separate inline
  # policy (below) - adding it here exceeds the 6144-char managed policy quota.

  # Linux node role
  node_iam_role_name            = "${var.cluster_name}-karpenter-node-linux"
  node_iam_role_use_name_prefix = false
  node_iam_role_additional_policies = {
    ssm = "arn:${local.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
  }
  node_iam_role_attach_cni_policy = false # aws-node uses EKS Pod Identity
  access_entry_type               = "EC2_LINUX"

  # Spot interruption, rebalance, scheduled maintenance, instance state change
  enable_spot_termination = true
  queue_name              = "${var.cluster_name}-karpenter"

  tags = local.tags
}

# ---------------------------------------------------------------------------
# Windows node role + access entry (EC2_WINDOWS)
# ---------------------------------------------------------------------------
data "aws_iam_policy_document" "ec2_assume" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "karpenter_windows_node" {
  count              = var.enable_windows ? 1 : 0
  name               = "${var.cluster_name}-karpenter-node-windows"
  assume_role_policy = data.aws_iam_policy_document.ec2_assume.json
  tags               = local.tags
}

resource "aws_iam_role_policy_attachment" "karpenter_windows_node" {
  for_each = var.enable_windows ? toset([
    "AmazonEKSWorkerNodePolicy",
    "AmazonEC2ContainerRegistryPullOnly",
    "AmazonSSMManagedInstanceCore",
    "CloudWatchAgentServerPolicy", # HostProcess CloudWatch agent / Fluent Bit (no Pod Identity on Windows)
  ]) : toset([])

  role       = aws_iam_role.karpenter_windows_node[0].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/${each.value}"
}

resource "aws_eks_access_entry" "karpenter_windows_node" {
  count         = var.enable_windows ? 1 : 0
  cluster_name  = module.eks.cluster_name
  principal_arn = aws_iam_role.karpenter_windows_node[0].arn
  type          = "EC2_WINDOWS"
  tags          = local.tags
}

# Allow the Karpenter controller to pass the Windows node role (kept out of the
# module's managed policy, which is already close to the IAM PolicySize quota).
data "aws_iam_policy_document" "karpenter_pass_windows_role" {
  count = var.enable_windows ? 1 : 0
  statement {
    sid       = "AllowPassingWindowsNodeRole"
    actions   = ["iam:PassRole"]
    resources = [aws_iam_role.karpenter_windows_node[0].arn]
    condition {
      test     = "StringEquals"
      variable = "iam:PassedToService"
      values   = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role_policy" "karpenter_pass_windows_role" {
  count  = var.enable_windows ? 1 : 0
  name   = "pass-windows-node-role"
  role   = module.karpenter.iam_role_name
  policy = data.aws_iam_policy_document.karpenter_pass_windows_role[0].json
}
