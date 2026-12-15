# ---------------------------------------------------------------------------
# Proof, not promises: Flow Logs record every accept and reject; Reachability Analyzer proves the paths.
# ---------------------------------------------------------------------------
resource "aws_cloudwatch_log_group" "flow_logs" {
  name              = "/halcyon/trk101/vpc-flow-logs"
  retention_in_days = 7
}

data "aws_iam_policy_document" "flow_logs_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["vpc-flow-logs.amazonaws.com"]
    }
    condition {
      test     = "StringEquals"
      variable = "aws:SourceAccount"
      values   = [local.account]
    }
  }
}

resource "aws_iam_role" "flow_logs" {
  name               = "${local.name}-flow-logs"
  assume_role_policy = data.aws_iam_policy_document.flow_logs_trust.json
}

resource "aws_iam_role_policy" "flow_logs" {
  role = aws_iam_role.flow_logs.id
  policy = jsonencode({
    Version = "2012-10-17"
    Statement = [{
      Effect   = "Allow"
      Action   = ["logs:CreateLogStream", "logs:PutLogEvents", "logs:DescribeLogGroups", "logs:DescribeLogStreams"]
      Resource = ["${aws_cloudwatch_log_group.flow_logs.arn}", "${aws_cloudwatch_log_group.flow_logs.arn}:*"]
    }]
  })
}

resource "aws_flow_log" "vpc" {
  vpc_id                   = aws_vpc.halcyon.id
  traffic_type             = "ALL"
  log_destination_type     = "cloud-watch-logs"
  log_destination          = aws_cloudwatch_log_group.flow_logs.arn
  iam_role_arn             = aws_iam_role.flow_logs.arn
  max_aggregation_interval = 60
  # Custom format: flow-direction and traffic-path show which way a packet went and which door it tried.
  log_format = "$${version} $${account-id} $${interface-id} $${srcaddr} $${dstaddr} $${srcport} $${dstport} $${protocol} $${packets} $${bytes} $${start} $${end} $${action} $${log-status} $${vpc-id} $${subnet-id} $${flow-direction} $${traffic-path} $${pkt-srcaddr} $${pkt-dstaddr}"
}

# ---------- Reachability Analyzer (each analysis is billed; two per apply) ----------
resource "aws_ec2_network_insights_path" "to_kb_endpoint" {
  count            = local.create_agent_endpoint ? 1 : 0
  source           = aws_network_interface.probe.id
  destination      = aws_vpc_endpoint.bedrock_agent_runtime[0].id
  protocol         = "tcp"
  destination_port = 443
  tags             = { Name = "${local.name}-app-to-bedrock-agent-runtime" }
}

resource "aws_ec2_network_insights_analysis" "to_kb_endpoint" {
  count                    = local.create_agent_endpoint ? 1 : 0
  network_insights_path_id = aws_ec2_network_insights_path.to_kb_endpoint[0].id
  wait_for_completion      = true
}

resource "aws_ec2_network_insights_path" "to_internet" {
  source   = aws_network_interface.probe.id
  protocol = "tcp"
  # An internet address isn't an AWS resource, so the API wants it as a filter at the source
  # (a bare destination_ip is refused: "must include either the Destination parameter or FilterAtSource.DestinationAddress").
  filter_at_source {
    destination_address = "1.1.1.1"
    destination_port_range {
      from_port = 443
      to_port   = 443
    }
  }
  tags = { Name = "${local.name}-app-to-internet" }
}

# Re-run the apply-time analysis whenever the egress design changes (otherwise it keeps the old answer).
resource "terraform_data" "egress_design" {
  input = var.legacy_open_egress
}

resource "aws_ec2_network_insights_analysis" "to_internet" {
  network_insights_path_id = aws_ec2_network_insights_path.to_internet.id
  wait_for_completion      = true
  lifecycle {
    replace_triggered_by = [terraform_data.egress_design]
  }
  # This analysis is a snapshot taken at apply time. verify.sh starts fresh analyses after any change.
  depends_on = [aws_route.legacy_app_default, aws_vpc_security_group_egress_rule.legacy_app_anywhere, aws_vpc_endpoint.s3]
}
