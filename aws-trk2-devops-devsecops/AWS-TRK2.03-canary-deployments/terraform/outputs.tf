output "containers_url" { value = "http://${aws_lb.this.dns_name}" }
output "servers_url" { value = "http://${aws_lb.this.dns_name}:8080" }
output "beanstalk_url" { value = "http://${aws_elastic_beanstalk_environment.production.cname}" }
output "function_name" { value = aws_lambda_function.estimate.function_name }
output "cluster" { value = aws_ecs_cluster.this.name }
output "asg" { value = aws_autoscaling_group.servers.name }
output "launch_template_id" { value = aws_launch_template.server.id }
output "image_pipeline_arn" { value = aws_imagebuilder_image_pipeline.golden.arn }
output "bundles_bucket" { value = aws_s3_bucket.bundles.id }
output "appconfig" {
  value = {
    app      = aws_appconfig_application.this.id
    env      = aws_appconfig_environment.production.environment_id
    profile  = aws_appconfig_configuration_profile.prompts.configuration_profile_id
    strategy = aws_appconfig_deployment_strategy.steady.id
  }
}
output "alarms" {
  value = {
    function   = aws_cloudwatch_metric_alarm.fn.alarm_name
    containers = aws_cloudwatch_metric_alarm.containers.alarm_name
    servers    = aws_cloudwatch_metric_alarm.servers.alarm_name
  }
}
