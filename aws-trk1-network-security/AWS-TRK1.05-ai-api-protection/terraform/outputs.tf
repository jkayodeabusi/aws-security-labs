output "region" { value = "us-east-1" }
output "cloudfront_domain" { value = aws_cloudfront_distribution.api.domain_name }
output "cloudfront_arn" { value = aws_cloudfront_distribution.api.arn }
output "api_direct_url" { value = aws_api_gateway_stage.prod.invoke_url }
output "edge_web_acl" { value = aws_wafv2_web_acl.edge.name }
output "edge_web_acl_arn" { value = aws_wafv2_web_acl.edge.arn }
output "customer_keys" {
  value     = { for k, v in random_password.customer_key : k => v.result }
  sensitive = true
}
output "inference_function" { value = aws_lambda_function.inference.function_name }
output "spend_alarm" { value = aws_cloudwatch_metric_alarm.spend.alarm_name }
output "logs_bucket" { value = aws_s3_bucket.logs.id }
output "door2" { value = var.enable_door2 }
output "notebook_instance_id" { value = var.enable_door2 ? aws_instance.notebook[0].id : "" }
output "notebook_eni" { value = var.enable_door2 ? aws_instance.notebook[0].primary_network_interface_id : "" }
output "research_vpc_id" { value = var.enable_door2 ? aws_vpc.research[0].id : "" }
output "firewall_name" { value = var.enable_door2 ? aws_networkfirewall_firewall.egress[0].name : "" }
output "firewall_endpoint" { value = local.fw_endpoint == null ? "" : local.fw_endpoint }
output "nfw_alert_log" { value = var.enable_door2 ? aws_cloudwatch_log_group.nfw_alert[0].name : "" }
output "dns_log" { value = var.enable_door2 ? aws_cloudwatch_log_group.dns[0].name : "" }
output "break_bypass" { value = var.break_bypass }
output "appliance_instance_id" { value = local.gw == 1 ? aws_instance.appliance[0].id : "" }
output "customer_function" { value = aws_lambda_function.customer.function_name }
output "usage_plan_id" { value = aws_api_gateway_usage_plan.customers.id }
