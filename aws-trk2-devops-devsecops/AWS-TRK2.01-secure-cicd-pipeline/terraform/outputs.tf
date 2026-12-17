output "connection_arn" {
  description = "Finish the GitHub handshake for this connection in the console (it starts PENDING)"
  value       = aws_codestarconnections_connection.github.arn
}
output "connection_status" { value = aws_codestarconnections_connection.github.connection_status }
output "pipeline_name" { value = aws_codepipeline.claims.name }
output "build_project" { value = aws_codebuild_project.build.name }
output "artifact_bucket" { value = aws_s3_bucket.artifacts.bucket }
output "artifact_key_arn" { value = aws_kms_key.artifacts.arn }
output "codeartifact_domain" { value = aws_codeartifact_domain.halcyon.domain }
output "staging_instance_id" { value = module.staging_server.instance_id }
output "prod_instance_id" { value = module.prod_server.instance_id }
output "prod_deploy_role_arn" { value = aws_iam_role.prod_deploy.arn }
output "pipeline_role_arn" { value = aws_iam_role.pipeline.arn }
output "prod_app" { value = module.prod_server.app_name }
output "explainer_function" { value = var.enable_build_explainer ? aws_lambda_function.explainer[0].function_name : null }
