output "name" { value = local.name }
output "url" { value = aws_api_gateway_stage.live.invoke_url }
output "service" { value = local.service }
output "log_group" { value = aws_cloudwatch_log_group.app.name }
output "fault" { value = aws_ssm_parameter.fault.name }
output "prometheus" { value = aws_prometheus_workspace.this.prometheus_endpoint }
output "canary" { value = aws_synthetics_canary.ask.name }
output "alarm" { value = aws_cloudwatch_metric_alarm.canary.alarm_name }
output "promise_seconds" { value = var.promise_seconds }
output "investigator_role" { value = one(aws_iam_role.investigator[*].arn) }
output "agent_space" { value = one(aws_devopsagent_agent_space.this[*].agent_space_id) }
output "rum_monitor" { value = aws_rum_app_monitor.this.name }
output "grafana" { value = one(aws_grafana_workspace.this[*].endpoint) }

output "agent_web_role" { value = var.enable_ops_agent ? aws_iam_role.ops_agent_web[0].arn : "" }
