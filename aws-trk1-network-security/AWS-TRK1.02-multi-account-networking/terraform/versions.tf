terraform {
  required_version = ">= 1.9.0"

  required_providers {
    aws = {
      source  = "hashicorp/aws"
      version = "~> 6.75"
    }
    archive = {
      source  = "hashicorp/archive"
      version = "~> 2.7"
    }
  }
}

locals {
  default_tags = {
    Project   = "halcyon-mutual"
    Episode   = "AWS-TRK1.02"
    ManagedBy = "terraform"
  }
}

# Halcyon's home Region: Transit Gateway, VPC Lattice, the servers, the callers and ECS.
provider "aws" {
  region = var.region
  default_tags { tags = local.default_tags }
}

# The rival's second Region. Used only when enable_cloud_wan = true (the rival-west VPC).
provider "aws" {
  alias  = "west"
  region = var.west_region
  default_tags { tags = local.default_tags }
}
