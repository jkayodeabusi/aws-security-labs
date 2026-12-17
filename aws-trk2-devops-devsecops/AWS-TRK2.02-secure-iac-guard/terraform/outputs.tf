output "rules_bucket" { value = aws_s3_bucket.rules.id }
output "rules_uri" { value = "s3://${aws_s3_bucket.rules.id}/${aws_s3_object.rules.key}" }
output "stack_set" { value = aws_cloudformation_stack_set.baseline.name }
output "developer_role_arn" { value = local.developer_role_arn }
output "deploy_role_arn" { value = local.deploy_role_arn }
output "portfolio_id" { value = aws_servicecatalog_portfolio.blocks.id }
output "product_id" { value = aws_servicecatalog_product.network.id }
output "catalog_bucket" { value = aws_s3_bucket.catalog.id }
