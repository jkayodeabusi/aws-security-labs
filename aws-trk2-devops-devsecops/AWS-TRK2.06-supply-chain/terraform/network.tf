data "aws_availability_zones" "up" {
  state = "available"
  filter {
    name   = "opt-in-status"
    values = ["opt-in-not-required"]
  }
}

data "aws_caller_identity" "me" {}

locals {
  name     = "halcyon-trk206"
  account  = data.aws_caller_identity.me.account_id
  registry = "${local.account}.dkr.ecr.${var.region}.amazonaws.com"
  eks      = var.enable_eks ? 1 : 0
}

resource "random_id" "suffix" {
  byte_length = 4
}

# The network only exists for the cluster.
resource "aws_vpc" "this" {
  count                = local.eks
  cidr_block           = "10.66.0.0/16"
  enable_dns_hostnames = true
  tags                 = { Name = local.name }
}

resource "aws_internet_gateway" "this" {
  count  = local.eks
  vpc_id = aws_vpc.this[0].id
}

resource "aws_subnet" "public" {
  count                   = local.eks * 2
  vpc_id                  = aws_vpc.this[0].id
  cidr_block              = cidrsubnet(aws_vpc.this[0].cidr_block, 8, count.index)
  availability_zone       = data.aws_availability_zones.up.names[count.index]
  map_public_ip_on_launch = true # no NAT gateway, to keep the lab cheap; nothing accepts traffic from the internet
  tags                    = { Name = "${local.name}-public-${count.index + 1}" }
}

resource "aws_route_table" "public" {
  count  = local.eks
  vpc_id = aws_vpc.this[0].id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.this[0].id
  }
}

resource "aws_route_table_association" "public" {
  count          = local.eks * 2
  subnet_id      = aws_subnet.public[count.index].id
  route_table_id = aws_route_table.public[0].id
}
