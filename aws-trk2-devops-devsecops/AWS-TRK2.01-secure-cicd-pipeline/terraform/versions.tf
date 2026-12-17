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
    time = {
      source  = "hashicorp/time"
      version = "~> 0.13"
    }
  }
}

locals {
  default_tags = {
    Project   = "halcyon-mutual"
    Episode   = "AWS-TRK2.01"
    ManagedBy = "terraform"
  }
}

# Two accounts, one Terraform run. Terraform assumes a role into each account
# (or uses your credentials directly for tooling: tooling_assume_role = false).
# In an Organization, OrganizationAccountAccessRole exists in every account
# created by Organizations. Use a narrower role in real life.
provider "aws" {
  alias  = "tooling"
  region = var.region
  # Off when your credentials already belong to the tooling account.
  dynamic "assume_role" {
    for_each = var.tooling_assume_role ? [1] : []
    content {
      role_arn     = "arn:aws:iam::${var.tooling_account_id}:role/${var.admin_role_name}"
      session_name = "trk201-tooling"
    }
  }
  default_tags { tags = merge(local.default_tags, { Account = "tooling" }) }
}

provider "aws" {
  alias  = "prod"
  region = var.region
  assume_role {
    role_arn     = "arn:aws:iam::${var.prod_account_id}:role/${var.admin_role_name}"
    session_name = "trk201-prod"
  }
  default_tags { tags = merge(local.default_tags, { Account = "production" }) }
}
