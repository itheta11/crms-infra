output "cluster_name" {
  value = module.eks.cluster_name
}

output "cluster_endpoint" {
  value = module.eks.cluster_endpoint
}

output "kubeconfig_command" {
  value = "aws eks update-kubeconfig --name ${module.eks.cluster_name} --region ${var.region} --profile ${var.aws_profile}"
}

output "node_security_group_id" {
  value = module.eks.node_security_group_id
}

output "windows_node_security_group_ids" {
  value = { for k, sg in aws_security_group.windows_nodes : k => sg.id }
}

output "karpenter" {
  value = {
    controller_role_arn = module.karpenter.iam_role_arn
    node_role_linux     = module.karpenter.node_iam_role_name
    node_role_windows   = var.enable_windows ? aws_iam_role.karpenter_windows_node[0].name : null
    interruption_queue  = module.karpenter.queue_name
  }
}

output "gitops_metadata" {
  description = "Metadata published to Argo CD via the cluster secret annotations."
  value       = local.gitops_metadata
}

output "private_dns" {
  description = "Values for the InfoBlox ServiceNow forward-zone request."
  value = local.create_private_dns ? {
    zone_name        = aws_route53_zone.private[0].name
    zone_id          = aws_route53_zone.private[0].zone_id
    additional_zones = { for n, z in aws_route53_zone.additional : n => z.zone_id }
    # RECONSTRUCTED: the ends of the next two lines (after "ip.ip]" and "Add/Delete; availa") were cut off in the photo
    inbound_endpoint_ips = local.create_dns_endpoint ? [for ip in aws_route53_resolver_endpoint.inbound[0].ip_address : ip.ip] : []
    servicenow_request   = "Enterprise DDI Services - DNS, DHCP and IPAM -> DNS Naming - DNS Zone Request - Add/Delete; available in ServiceNow"
  } : null
}
