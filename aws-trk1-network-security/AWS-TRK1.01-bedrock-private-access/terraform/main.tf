data "aws_caller_identity" "current" {}
data "aws_partition" "current" {}

data "aws_availability_zones" "available" {
  state = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

resource "random_id" "suffix" {
  byte_length = 3
}

locals {
  name      = "halcyon-trk101"
  suffix    = random_id.suffix.hex
  account   = data.aws_caller_identity.current.account_id
  partition = data.aws_partition.current.partition
  azs       = slice(data.aws_availability_zones.available.names, 0, var.az_count)

  vpc_cidr = aws_vpc.halcyon.cidr_block

  # A model ID with a geography prefix (us., eu., apac., global.) is a cross-Region inference profile.
  is_inference_profile = can(regex("^(us|eu|apac|jp|au|ca|global)\\.", var.generation_model_id))
  base_model_id        = local.is_inference_profile ? join(".", slice(split(".", var.generation_model_id), 1, length(split(".", var.generation_model_id)))) : var.generation_model_id

  generation_model_arn = local.is_inference_profile ? "arn:${local.partition}:bedrock:${var.region}:${local.account}:inference-profile/${var.generation_model_id}" : "arn:${local.partition}:bedrock:${var.region}::foundation-model/${var.generation_model_id}"

  # What the assistant may invoke. A cross-Region profile can route to the base model in other regions.
  model_resource_arns = distinct(compact([
    local.generation_model_arn,
    "arn:${local.partition}:bedrock:*::foundation-model/${local.base_model_id}",
  ]))

  embedding_model_arn = "arn:${local.partition}:bedrock:${var.region}::foundation-model/${var.embedding_model_id}"
}
