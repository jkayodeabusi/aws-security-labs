output "zone_name" { value = var.zone_name }
output "zone_id" { value = aws_route53_zone.hailwatch.zone_id }
output "name_servers" { value = aws_route53_zone.hailwatch.name_servers }
output "dnssec" { value = var.enable_dnssec }
output "cloudfront_domain" { value = aws_cloudfront_distribution.web.domain_name }
output "api_a" { value = module.region_a.api_url }
output "api_b" { value = var.enable_second_region ? module.region_b[0].api_url : "" }
output "alb_a" { value = module.region_a.alb_dns }
output "alb_b" { value = var.enable_second_region ? module.region_b[0].alb_dns : "" }
output "nlb_a" { value = module.region_a.nlb_dns }
output "app_function_a" { value = module.region_a.app_function }
output "alb_a_suffix" { value = module.region_a.alb_arn_suffix }
output "tg_a_suffix" { value = module.region_a.tg_arn_suffix }
output "health_check_ids" { value = { for k, v in aws_route53_health_check.api : k => v.id } }
output "ga_dns" { value = var.enable_global_accelerator ? aws_globalaccelerator_accelerator.partners[0].dns_name : "" }
output "ga_ips" { value = var.enable_global_accelerator ? flatten(aws_globalaccelerator_accelerator.partners[0].ip_sets[*].ip_addresses) : [] }
output "photos_bucket" { value = aws_s3_bucket.photos.id }
output "ledger_table" { value = aws_dynamodb_table.ledger.name }
output "insurer_keys" {
  value     = local.keys
  sensitive = true
}
output "internet_monitor" { value = var.enable_internet_monitor ? aws_internetmonitor_monitor.customers[0].monitor_name : "" }
output "network_monitor" { value = var.enable_network_monitor && var.enable_second_region ? aws_networkmonitor_monitor.partners[0].monitor_name : "" }
output "partner_ip" { value = local.partner_ip }
