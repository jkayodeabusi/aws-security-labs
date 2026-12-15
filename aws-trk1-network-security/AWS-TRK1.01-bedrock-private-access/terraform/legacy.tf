# ---------------------------------------------------------------------------
# BEFORE: Halcyon's old design (legacy_open_egress = true).
# Everything leaves through a NAT gateway to public endpoints. It works, so nobody questioned it.
# ---------------------------------------------------------------------------
resource "aws_subnet" "legacy_public" {
  count             = var.legacy_open_egress ? 1 : 0
  vpc_id            = aws_vpc.halcyon.id
  availability_zone = local.azs[0]
  cidr_block        = cidrsubnet(local.vpc_cidr, 8, 20)
  tags              = { Name = "${local.name}-legacy-public" }
}

resource "aws_internet_gateway" "legacy" {
  count  = var.legacy_open_egress ? 1 : 0
  vpc_id = aws_vpc.halcyon.id
  tags   = { Name = "${local.name}-legacy-igw" }
}

resource "aws_route_table" "legacy_public" {
  count  = var.legacy_open_egress ? 1 : 0
  vpc_id = aws_vpc.halcyon.id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.legacy[0].id
  }
  tags = { Name = "${local.name}-legacy-public-rt" }
}

resource "aws_route_table_association" "legacy_public" {
  count          = var.legacy_open_egress ? 1 : 0
  subnet_id      = aws_subnet.legacy_public[0].id
  route_table_id = aws_route_table.legacy_public[0].id
}

resource "aws_eip" "legacy_nat" {
  count  = var.legacy_open_egress ? 1 : 0
  domain = "vpc"
  tags   = { Name = "${local.name}-legacy-nat-eip" }
}

resource "aws_nat_gateway" "legacy" {
  count         = var.legacy_open_egress ? 1 : 0
  allocation_id = aws_eip.legacy_nat[0].id
  subnet_id     = aws_subnet.legacy_public[0].id
  tags          = { Name = "${local.name}-legacy-nat" }
  depends_on    = [aws_internet_gateway.legacy]
}

resource "aws_route" "legacy_app_default" {
  count                  = var.legacy_open_egress ? 1 : 0
  route_table_id         = aws_route_table.app.id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.legacy[0].id
}

resource "aws_vpc_security_group_egress_rule" "legacy_app_anywhere" {
  count             = var.legacy_open_egress ? 1 : 0
  security_group_id = aws_security_group.app.id
  description       = "LEGACY: HTTPS to anywhere"
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  cidr_ipv4         = "0.0.0.0/0"
}
