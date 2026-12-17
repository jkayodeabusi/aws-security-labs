# AWS-TRK2.02 exit 4: Terraform through the Cloud Control API (awscc provider), as the developer.
# The Guard Hook's CLOUD_CONTROL target must stop the security group.
terraform {
  required_providers {
    awscc = { source = "hashicorp/awscc", version = "~> 1.112" }
  }
}

variable "region" {
  type    = string
  default = "us-east-1"
}
variable "developer_role_arn" { type = string }
variable "deploy_role_arn" { type = string }

provider "awscc" {
  region   = var.region
  role_arn = var.deploy_role_arn # Cloud Control does the work with the deploy role
  assume_role = {
    role_arn = var.developer_role_arn # Terraform runs as the developer
  }
}

resource "awscc_ec2_vpc" "worker" {
  cidr_block = "10.92.0.0/24"
}

resource "awscc_ec2_security_group" "worker" {
  group_description = "claims worker (terraform awscc)"
  vpc_id            = awscc_ec2_vpc.worker.id
  security_group_ingress = [{
    ip_protocol = "tcp"
    from_port   = 22
    to_port     = 22
    cidr_ip     = "0.0.0.0/0"
  }]
}
