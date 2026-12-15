# VPC IP Address Manager: Halcyon's address space is allocated, not typed by hand.
# Advanced tier: the Free tier cannot create pools in the private scope (checked in a real deploy, 2026-12-13).
# Advanced costs $0.00027 per active IP address per hour: a few cents for this lab's handful of addresses.
# One IPAM per account is the usual setup: if you already have one, set enable_ipam = false.

resource "aws_vpc_ipam" "halcyon" {
  count       = var.enable_ipam ? 1 : 0
  description = "Halcyon Mutual address plan"
  tier        = "advanced"

  operating_regions {
    region_name = var.region
  }
}

resource "aws_vpc_ipam_pool" "private" {
  count                             = var.enable_ipam ? 1 : 0
  description                       = "Halcyon private IPv4 - ${var.region}"
  address_family                    = "ipv4"
  ipam_scope_id                     = aws_vpc_ipam.halcyon[0].private_default_scope_id
  locale                            = var.region
  allocation_default_netmask_length = 16
  allocation_min_netmask_length     = 16
  allocation_max_netmask_length     = 24
}

resource "aws_vpc_ipam_pool_cidr" "private" {
  count        = var.enable_ipam ? 1 : 0
  ipam_pool_id = aws_vpc_ipam_pool.private[0].id
  cidr         = var.ipam_pool_cidr
}
