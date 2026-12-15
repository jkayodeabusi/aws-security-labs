output "region" { value = var.region }
output "vpc_id" { value = aws_vpc.halcyon.id }
output "vpc_cidr" { value = aws_vpc.halcyon.cidr_block }
output "vpc_ipv6_cidr" { value = aws_vpc.halcyon.ipv6_cidr_block }
output "assistant_function" { value = aws_lambda_function.assistant.function_name }
output "knowledge_base_id" { value = aws_bedrockagent_knowledge_base.claims.id }
output "data_source_id" { value = aws_bedrockagent_data_source.claims_docs.data_source_id }
output "claims_bucket" { value = aws_s3_bucket.claims_docs.id }
output "flow_log_group" { value = aws_cloudwatch_log_group.flow_logs.name }
output "generation_model_arn" { value = local.generation_model_arn }

output "reachability_path_to_kb_endpoint" {
  value = try(aws_ec2_network_insights_path.to_kb_endpoint[0].id, "")
}
output "reachability_path_to_internet" {
  value = aws_ec2_network_insights_path.to_internet.id
}
output "reachability_at_apply" {
  value = {
    app_to_kb_endpoint = try(aws_ec2_network_insights_analysis.to_kb_endpoint[0].path_found, null)
    app_to_internet    = aws_ec2_network_insights_analysis.to_internet.path_found
  }
}

output "broker_client_function" {
  value = try(aws_lambda_function.broker_client[0].function_name, "")
}
output "endpoint_service_name" {
  value = try(aws_vpc_endpoint_service.assistant[0].service_name, "")
}
output "mirror_sensor_instance" {
  value = try(aws_instance.sensor[0].id, "")
}
output "mode" {
  value = var.legacy_open_egress ? "BEFORE (legacy NAT design)" : (var.break_remove_agent_endpoint ? "BROKEN (agent endpoint removed)" : "AFTER (private access)")
}
