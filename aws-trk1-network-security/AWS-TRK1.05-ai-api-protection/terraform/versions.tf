terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 6.75" }
    archive = { source = "hashicorp/archive", version = "~> 2.7" }
    random  = { source = "hashicorp/random", version = "~> 3.7" }
  }
}

locals {
  default_tags = { Project = "obttivityai", Episode = "AWS-TRK1.05", ManagedBy = "terraform" }
}

# us-east-1: CloudFront-scope WAF web ACLs must be created here.
provider "aws" {
  region = "us-east-1"
  default_tags { tags = local.default_tags }
}
