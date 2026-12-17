terraform {
  required_version = ">= 1.9"
  required_providers {
    aws    = { source = "hashicorp/aws", version = "~> 6.75" }
    random = { source = "hashicorp/random", version = "~> 3.7" }
  }
}

# The governance account: the rules bucket and the StackSet (in this lab, the Organization's management account,
# which is the only place a service-managed StackSet can be administered from without a delegated administrator).
provider "aws" {
  region = var.region
  default_tags { tags = { Project = "halcyon-mutual", Episode = "AWS-TRK2.02" } }
}

# The development account: the Service Catalog portfolio teams launch from.
provider "aws" {
  alias  = "dev"
  region = var.region
  assume_role { role_arn = "arn:aws:iam::${var.dev_account_id}:role/${var.admin_role_name}" }
  default_tags { tags = { Project = "halcyon-mutual", Episode = "AWS-TRK2.02" } }
}
