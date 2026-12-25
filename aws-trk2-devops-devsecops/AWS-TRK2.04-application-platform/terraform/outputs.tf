output "registry" { value = local.registry }
output "name" { value = local.name }
output "data_bucket" { value = aws_s3_bucket.data.id }
output "claims_url" { value = "http://${aws_lb.this.dns_name}" }
output "build_project" { value = aws_codebuild_project.images.name }
output "function_name" { value = aws_lambda_function.receipts.function_name }
output "subnets" { value = aws_subnet.public[*].id }
output "express" { value = { execution = aws_iam_role.execution.arn, infrastructure = aws_iam_role.express.arn } }
output "eks_cluster" { value = var.enable_eks ? aws_eks_cluster.this[0].name : "" }
