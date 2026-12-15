output "region" { value = var.region }
output "account_id" { value = local.account }

output "mode" {
  value = join(" + ", compact([
    var.break_blackhole ? "BROKEN (blackhole route)" : "AFTER",
    var.enable_service_connect ? "service-connect" : "",
    var.enable_cloud_wan ? "cloud-wan" : "",
    var.enable_cloud_wan && var.stress_mistag ? "STRESS (mis-tagged attachment)" : "",
    var.enable_flow_monitor ? "flow-monitor" : "",
  ]))
}

output "break_blackhole" { value = var.break_blackhole }
output "transit_gateway_id" { value = aws_ec2_transit_gateway.hub.id }
output "tgw_route_table_prod" { value = aws_ec2_transit_gateway_route_table.seg["prod"].id }
output "tgw_route_table_dev" { value = aws_ec2_transit_gateway_route_table.seg["dev"].id }
output "ram_share_arn" { value = aws_ram_resource_share.tgw.arn }

output "server_ips" {
  value = { for k, v in aws_instance.server : k => v.private_ip }
}

output "caller_functions" {
  value = { for k, v in aws_lambda_function.caller : k => v.function_name }
}

output "lattice_urls" {
  description = "https:// URL of each VPC Lattice service (default domain)"
  value       = { for k, v in aws_vpclattice_service.svc : k => "https://${v.dns_entry[0].domain_name}/" }
}

output "reachability_path_to_quotes" { value = aws_ec2_network_insights_path.to_quotes.id }
output "reachability_path_to_dev" { value = aws_ec2_network_insights_path.to_dev.id }

output "ecs_log_group" { value = var.enable_service_connect ? aws_cloudwatch_log_group.ecs[0].name : "" }

output "global_network_id" { value = var.enable_cloud_wan ? aws_networkmanager_global_network.group[0].id : "" }
output "core_network_id" { value = var.enable_cloud_wan ? aws_networkmanager_core_network.group[0].id : "" }
output "cloudwan_home_edge" { value = var.cloudwan_regions[0] }
output "mistag_attachment_id" {
  value = var.enable_cloud_wan && var.stress_mistag ? aws_networkmanager_vpc_attachment.home["dev"].id : ""
}
output "cloudwan_dryrun_policy" {
  description = "The policy with one change (shared also shared with dev), for the Dry Run"
  value       = data.aws_networkmanager_core_network_policy_document.dryrun.json
}

output "flow_monitor_name" {
  description = "Network Flow Monitor monitor for claims -> rival_quotes (exhibit H); read it with scripts/flowmonitor.sh"
  value       = var.enable_flow_monitor ? aws_networkflowmonitor_monitor.claims_to_quotes[0].monitor_name : null
}
