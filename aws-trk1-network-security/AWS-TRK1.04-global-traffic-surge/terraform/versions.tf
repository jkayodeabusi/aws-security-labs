terraform {
  required_version = ">= 1.9.0"
  required_providers {
    aws     = { source = "hashicorp/aws", version = "~> 6.75" }
    archive = { source = "hashicorp/archive", version = "~> 2.7" }
    random  = { source = "hashicorp/random", version = "~> 3.7" }
  }
}

locals {
  default_tags = { Project = "hailwatch", Episode = "AWS-TRK1.04", ManagedBy = "terraform" }
}

# Region A, and everything global (Route 53, DNSSEC's KMS key, CloudFront) lives here
provider "aws" {
  region = "us-east-1"
  default_tags { tags = local.default_tags }
}

# Region B. Global Accelerator's API also lives in us-west-2.
provider "aws" {
  alias  = "west"
  region = "us-west-2"
  default_tags { tags = local.default_tags }
}
