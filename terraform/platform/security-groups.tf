################################################################################
# RECONSTRUCTED: original lines 1-12 (this header) were not photographed.
# Windows node security groups. Kubernetes NetworkPolicies are not enforced on Windows nodes (AWS limitation), so the
# isolation there is done with security groups: one shared group, plus one per Windows tenant with dedicated nodes.
# Karpenter finds them by the tag crms.io/node-sg. The Linux node group comes from the EKS module (eks.tf).
################################################################################

locals {
  windows_node_sgs = var.enable_windows ? merge(
    { "windows-shared" = "Shared Windows worker nodes" },
    { for k, _ in local.windows_dedicated_tenants : "tenant-${k}" => "Dedicated Windows nodes for tenant ${k}" },
  ) : {}
}

resource "aws_security_group" "windows_nodes" {
  for_each = local.windows_node_sgs

  name        = "${var.cluster_name}-${each.key}"
  description = each.value
  vpc_id      = var.vpc_id

  tags = merge(local.tags, {
    Name                                        = "${var.cluster_name}-${each.key}"
    "karpenter.sh/discovery"                    = var.cluster_name
    "crms.io/node-sg"                           = each.key
    "kubernetes.io/cluster/${var.cluster_name}" = "owned" # LBC backend SG rule management
  })

  lifecycle {
    create_before_destroy = true
  }
}

resource "aws_vpc_security_group_egress_rule" "windows_all" {
  for_each          = aws_security_group.windows_nodes
  security_group_id = each.value.id
  description       = "All egress"
  ip_protocol       = "-1"
  cidr_ipv4         = "0.0.0.0/0"
}

resource "aws_vpc_security_group_ingress_rule" "windows_self" {
  for_each                     = aws_security_group.windows_nodes
  security_group_id            = each.value.id
  description                  = "Same isolation group (node/pod to node/pod)"
  ip_protocol                  = "-1"
  referenced_security_group_id = each.value.id
}

resource "aws_vpc_security_group_ingress_rule" "windows_from_control_plane" {
  for_each                     = aws_security_group.windows_nodes
  security_group_id            = each.value.id
  description                  = "Control plane to kubelet / webhooks"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 65535
  referenced_security_group_id = module.eks.cluster_security_group_id
}

resource "aws_vpc_security_group_ingress_rule" "windows_kubelet_from_linux" {
  for_each                     = aws_security_group.windows_nodes
  security_group_id            = each.value.id
  description                  = "metrics-server / Prometheus to kubelet (authn+authz protected)"
  ip_protocol                  = "tcp"
  from_port                    = 10250
  to_port                      = 10250
  referenced_security_group_id = module.eks.node_security_group_id
}

resource "aws_vpc_security_group_ingress_rule" "windows_exporter_from_linux" {
  for_each                     = aws_security_group.windows_nodes
  security_group_id            = each.value.id
  description                  = "Prometheus to windows-exporter"
  ip_protocol                  = "tcp"
  from_port                    = 9182
  to_port                      = 9182
  referenced_security_group_id = module.eks.node_security_group_id
}

# Windows -> Linux: allowed at SG level; Linux-side NetworkPolicies decide.
# (Needed at minimum for CoreDNS, which only runs on Linux.)
resource "aws_vpc_security_group_ingress_rule" "linux_from_windows" {
  for_each                     = aws_security_group.windows_nodes
  security_group_id            = module.eks.node_security_group_id
  description                  = "From ${each.key} (Linux NetworkPolicies enforce tenancy)"
  ip_protocol                  = "-1"
  referenced_security_group_id = each.value.id
}

# Control plane must reach Windows node webhooks/kubelet; it already reaches
# Linux nodes via module rules.
resource "aws_vpc_security_group_ingress_rule" "control_plane_from_windows" {
  for_each                     = aws_security_group.windows_nodes
  security_group_id            = module.eks.cluster_security_group_id
  description                  = "${each.key} nodes to API server"
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = each.value.id
}

################################################################################
# Optional VPC interface endpoints (only if TGW egress can't reach AWS APIs)
################################################################################

resource "aws_security_group" "vpc_endpoints" {
  count       = var.create_vpc_endpoints ? 1 : 0
  name        = "${var.cluster_name}-vpc-endpoints"
  description = "Interface endpoints for ${var.cluster_name}"
  vpc_id      = var.vpc_id
  tags        = merge(local.tags, { Name = "${var.cluster_name}-vpc-endpoints" })
}

resource "aws_vpc_security_group_ingress_rule" "vpc_endpoints" {
  for_each          = var.create_vpc_endpoints ? toset(data.aws_vpc.this.cidr_block_associations[*].cidr_block) : toset([])
  security_group_id = aws_security_group.vpc_endpoints[0].id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = each.value
}

resource "aws_vpc_endpoint" "interface" {
  for_each = var.create_vpc_endpoints ? toset(var.vpc_endpoint_services) : toset([])

  vpc_id              = var.vpc_id
  service_name        = "com.amazonaws.${var.region}.${each.value}"
  vpc_endpoint_type   = "Interface"
  subnet_ids          = var.system_node_subnet_ids
  security_group_ids  = [aws_security_group.vpc_endpoints[0].id]
  private_dns_enabled = true
  tags                = merge(local.tags, { Name = "${var.cluster_name}-${each.value}" })
}
