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
    random = {
      source  = "hashicorp/random"
      version = "~> 3.7"
    }
    time = {
      source  = "hashicorp/time"
      version = "~> 0.13"
    }
  }
}

locals {
  default_tags = {
    Project   = "halcyon-mutual"
    Episode   = "AWS-TRK1.03"
    ManagedBy = "terraform"
  }
}

provider "aws" {
  region = var.region
  default_tags { tags = local.default_tags }
}
