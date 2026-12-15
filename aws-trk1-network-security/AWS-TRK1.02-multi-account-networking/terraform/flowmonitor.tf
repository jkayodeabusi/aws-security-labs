# LINE 7 · See it working: CloudWatch Network Flow Monitor (exhibit H). Off by default.
# The agent on the claims probe installs through Systems Manager (Distributor package
# AmazonCloudWatchNetworkFlowMonitorAgent) and publishes flow reports, so this option gives the claims VPC a way
# out: a public subnet, an internet gateway and a NAT gateway. Then a scope (this account, this Region) and a
# monitor for claims -> rival_quotes. Read the results with scripts/flowmonitor.sh after ~10-15 minutes.

locals { fm = var.enable_flow_monitor ? 1 : 0 }

resource "aws_internet_gateway" "claims" {
  count  = local.fm
  vpc_id = aws_vpc.this["claims"].id
  tags   = { Name = "${var.name_prefix}-claims-igw" }
}

resource "aws_subnet" "claims_public" {
  count             = local.fm
  vpc_id            = aws_vpc.this["claims"].id
  cidr_block        = "10.40.100.0/24"
  availability_zone = local.azs[0]
  tags              = { Name = "${var.name_prefix}-claims-public" }
}

resource "aws_route_table" "claims_public" {
  count  = local.fm
  vpc_id = aws_vpc.this["claims"].id
  route {
    cidr_block = "0.0.0.0/0"
    gateway_id = aws_internet_gateway.claims[0].id
  }
  tags = { Name = "${var.name_prefix}-claims-public-rt" }
}

resource "aws_route_table_association" "claims_public" {
  count          = local.fm
  subnet_id      = aws_subnet.claims_public[0].id
  route_table_id = aws_route_table.claims_public[0].id
}

resource "aws_eip" "claims_nat" {
  count  = local.fm
  domain = "vpc"
  tags   = { Name = "${var.name_prefix}-claims-nat" }
}

resource "aws_nat_gateway" "claims" {
  count         = local.fm
  allocation_id = aws_eip.claims_nat[0].id
  subnet_id     = aws_subnet.claims_public[0].id
  tags          = { Name = "${var.name_prefix}-claims-nat" }
  depends_on    = [aws_internet_gateway.claims]
}

resource "aws_route" "claims_out" {
  count                  = local.fm
  route_table_id         = aws_route_table.this["claims"].id
  destination_cidr_block = "0.0.0.0/0"
  nat_gateway_id         = aws_nat_gateway.claims[0].id
}

resource "aws_iam_role_policy_attachment" "probe_flow_monitor" {
  count      = local.fm
  role       = aws_iam_role.probe.name
  policy_arn = "arn:${data.aws_partition.p.partition}:iam::aws:policy/CloudWatchNetworkFlowMonitorAgentPublishPolicy"
}

# The agent: installed on the probe by an SSM association (it waits until the probe is online in Systems Manager).
resource "aws_ssm_association" "flow_monitor_agent" {
  count            = local.fm
  name             = "AWS-ConfigureAWSPackage"
  association_name = "${var.name_prefix}-flow-monitor-agent"
  parameters = {
    action = "Install"
    name   = "AmazonCloudWatchNetworkFlowMonitorAgent"
  }
  targets {
    key    = "InstanceIds"
    values = [aws_instance.probe.id]
  }
  depends_on = [aws_route.claims_out, aws_iam_role_policy_attachment.probe_flow_monitor]
}

# What Flow Monitor may look at: this account, this Region.
resource "aws_networkflowmonitor_scope" "this" {
  count = local.fm
  target {
    region = var.region
    target_identifier {
      target_type = "ACCOUNT"
      target_id {
        account_id = data.aws_caller_identity.me.account_id
      }
    }
  }
}

# The monitor: flows from the claims VPC to the rival's quotes VPC (over the Transit Gateway).
resource "aws_networkflowmonitor_monitor" "claims_to_quotes" {
  count        = local.fm
  monitor_name = "${var.name_prefix}-claims-to-quotes"
  scope_arn    = aws_networkflowmonitor_scope.this[0].scope_arn
  local_resource {
    type       = "AWS::EC2::VPC"
    identifier = aws_vpc.this["claims"].arn
  }
  remote_resource {
    type       = "AWS::EC2::VPC"
    identifier = aws_vpc.this["rival_quotes"].arn
  }
}
