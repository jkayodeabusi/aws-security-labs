# AWS-TRK1.02 · Connecting AWS Accounts and Regions Securely
# Halcyon Mutual buys a rival. The lab stands in for the group's accounts with one VPC per "account":
#   claims        10.40.0.0/16  Halcyon, prod   (Transit Gateway + Lattice client)
#   rival_policy  10.40.0.0/16  rival,   prod   (SAME RANGE as claims: reached only through VPC Lattice)
#   rival_quotes  10.46.0.0/16  rival,   prod   (Transit Gateway)
#   dev           10.45.0.0/16  Halcyon, dev    (Transit Gateway, separate route table)
#   shared        10.44.0.0/16  Halcyon, shared (Transit Gateway)
# Options add: ECS Service Connect inside the shared VPC (two public subnets + an internet gateway there),
# rival_west 10.47.0.0/16 in us-west-2 (Cloud WAN), the stress test (dev's Cloud WAN attachment re-tagged
# segment=prod) and a NAT gateway + Flow Monitor in claims. The lab stays within the default quota of 5 VPCs
# per Region (on top of the default VPC, which this lab never touches).

data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}
data "aws_availability_zones" "az" { state = "available" }

locals {
  account = data.aws_caller_identity.me.account_id
  azs     = slice(data.aws_availability_zones.az.names, 0, 2)

  vpcs = {
    claims       = { cidr = "10.40.0.0/16", segment = "prod", owner = "halcyon", on_tgw = true }
    rival_policy = { cidr = "10.40.0.0/16", segment = "prod", owner = "rival", on_tgw = false }
    rival_quotes = { cidr = "10.46.0.0/16", segment = "prod", owner = "rival", on_tgw = true }
    dev          = { cidr = "10.45.0.0/16", segment = "dev", owner = "halcyon", on_tgw = true }
    shared       = { cidr = "10.44.0.0/16", segment = "shared", owner = "halcyon", on_tgw = true }
  }
  tgw_vpcs = { for k, v in local.vpcs : k => v if v.on_tgw }

  # Two private subnets per VPC, one per AZ: x.x.10.0/24 and x.x.11.0/24
  subnets = merge([
    for k, v in local.vpcs : {
      for i, az in local.azs : "${k}-${i}" => { vpc = k, az = az, cidr = cidrsubnet(v.cidr, 8, 10 + i) }
    }
  ]...)

  # Every Halcyon/rival range sits inside 10.32.0.0/11, so one VPC route sends all group traffic to the
  # Transit Gateway. The VPC's own /16 (local route) is more specific and stays local.
  group_supernet = "10.32.0.0/11"
}

# Amazon Linux 2023, arm64, for the small test servers
data "aws_ssm_parameter" "al2023" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-arm64"
}

# VPC Lattice's managed prefix list (169.254.171.0/24): security groups allow Lattice by this list
data "aws_ec2_managed_prefix_list" "lattice" {
  name = "com.amazonaws.${var.region}.vpc-lattice"
}
