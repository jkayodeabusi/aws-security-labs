# AWS-TRK1.03 · AWS Hybrid Connectivity with Failover
# Halcyon Mutual's claims archive lives in its data centre. The lab simulates the data centre with a VPC:
#   data centre  172.16.0.0/16  one router (strongSwan + FRR + dnsmasq + the archive on :8080), reached
#                               ONLY through the Site-to-Site VPN, never by VPC peering or the transit gateway
#   claims       10.40.0.0/16   transit gateway attachment, Resolver endpoints, the claims reader
#   dev          10.45.0.0/16   no route to the data centre at all: gets its DNS from the Route 53 Profile
# The default VPC is never touched.

data "aws_caller_identity" "me" {}
data "aws_partition" "p" {}
data "aws_availability_zones" "az" { state = "available" }

resource "random_id" "suffix" { byte_length = 3 }

locals {
  name      = "halcyon-trk103"
  account   = data.aws_caller_identity.me.account_id
  partition = data.aws_partition.p.partition
  suffix    = random_id.suffix.hex
  azs       = slice(data.aws_availability_zones.az.names, 0, 2)

  dc_cidr     = "172.16.0.0/16"
  router_ip   = "172.16.1.10"
  claims_cidr = "10.40.0.0/16"
  dev_cidr    = "10.45.0.0/16"

  # The Resolver inbound endpoint gets fixed IPs so the data-centre DNS can forward to them.
  inbound_ips = ["10.40.10.53", "10.40.11.53"]

  embedding_model_arn = "arn:${local.partition}:bedrock:${var.region}::foundation-model/${var.embedding_model_id}"
}

# Ubuntu 24.04 LTS arm64 for the router (strongSwan, FRR and dnsmasq are in its archive)
data "aws_ssm_parameter" "ubuntu" {
  name = "/aws/service/canonical/ubuntu/server/24.04/stable/current/arm64/hvm/ebs-gp3/ami-id"
}
