################################################################################
# RECONSTRUCTED: original lines 1-17 (this header) were not photographed.
# Private DNS: Route53 PRIVATE zones of this cluster plus an INBOUND resolver endpoint with fixed IPs. The corporate DNS
# (InfoBlox) forwards the zones to those IPs. Without private_dns_zone_name, an existing zone (route53_zone_id) is used.
################################################################################

locals {
  create_private_dns  = var.private_dns_zone_name != null
  create_dns_endpoint = local.create_private_dns && var.create_dns_inbound_endpoint

  # All zones of this cluster (name => id).
  dns_zone_ids = local.create_private_dns ? merge(
    { (var.private_dns_zone_name) = aws_route53_zone.private[0].zone_id },
    { for n, z in aws_route53_zone.additional : n => z.zone_id },
  ) : { (var.parent_domain) = var.route53_zone_id }

  # Apps (tenants) live in parent_domain; platform UIs (Argo CD, Grafana) in
  # platform_domain. Both zones are managed by external-dns.
  platform_domain          = coalesce(var.platform_domain, var.parent_domain)
  route53_zone_id          = local.dns_zone_ids[var.parent_domain]
  platform_route53_zone_id = local.dns_zone_ids[local.platform_domain]

  # CIDRs known to host corporate DNS / InfoBlox services (AWS@corporate DevKit guidance)
  shell_dns_cidrs = [
    "10.0.0.0/8", "134.0.0.0/8", "138.0.0.0/8", "144.0.0.0/8", "145.0.0.0/8",
    "155.0.0.0/8", "156.0.0.0/8", "161.0.0.0/8", "172.0.0.0/8", "193.0.0.0/8",
  ]
}

resource "aws_route53_zone" "private" {
  count   = local.create_private_dns ? 1 : 0
  name    = var.private_dns_zone_name
  comment = "${var.cluster_name}: private zone, forwarded from corporate InfoBlox via the inbound resolver endpoint"

  vpc {
    vpc_id = var.vpc_id
  }

  tags = { Name = var.private_dns_zone_name }
}

# Extra private zones (e.g. example.internal). They are served by the SAME inbound
# resolver endpoint: the endpoint answers for every private zone associated
# with the VPC, so each InfoBlox forward zone points at the same two IPs.
resource "aws_route53_zone" "additional" {
  for_each = local.create_private_dns ? toset(var.additional_private_dns_zone_names) : toset([])
  name     = each.value
  comment  = "${var.cluster_name}: private zone, forwarded from corporate InfoBlox via the inbound resolver endpoint"

  vpc {
    vpc_id = var.vpc_id
  }

  tags = { Name = each.value }
}

resource "aws_security_group" "dns_inbound" {
  count       = local.create_dns_endpoint ? 1 : 0
  name        = "${var.cluster_name}-r53-inbound"
  description = "Route53 inbound resolver endpoint - DNS from corporate InfoBlox"
  vpc_id      = var.vpc_id
  tags        = { Name = "${var.cluster_name}-r53-inbound" }
}

resource "aws_vpc_security_group_ingress_rule" "dns_inbound" {
  for_each = local.create_dns_endpoint ? {
    for pair in setproduct(["tcp", "udp"], local.shell_dns_cidrs) : "${pair[0]}-${pair[1]}" => {
      protocol = pair[0]
      cidr     = pair[1]
    }
  } : {}

  security_group_id = aws_security_group.dns_inbound[0].id
  description       = "DNS (${upper(each.value.protocol)}) from corporate DNS/InfoBlox"
  ip_protocol       = each.value.protocol
  from_port         = 53
  to_port           = 53
  cidr_ipv4         = each.value.cidr
}

resource "aws_route53_resolver_endpoint" "inbound" {
  count              = local.create_dns_endpoint ? 1 : 0
  name               = "${var.cluster_name}-inbound"
  direction          = "INBOUND"
  security_group_ids = [aws_security_group.dns_inbound[0].id]

  # Fixed IPs - these are registered in InfoBlox, never let them change.
  dynamic "ip_address" {
    for_each = var.dns_inbound_endpoint_ips
    content {
      subnet_id = ip_address.key
      ip        = ip_address.value
    }
  }

  tags = { Name = "${var.cluster_name}-inbound" }
}
