# Reachability Analyzer paths (exhibit A and the segment check). verify.sh runs an analysis on each and deletes
# the analysis afterwards, so these paths can always be destroyed.

resource "aws_ec2_network_insights_path" "to_quotes" {
  source           = aws_instance.probe.id
  destination      = aws_instance.server["rival_quotes"].id
  destination_port = 8080
  protocol         = "tcp"
  tags             = { Name = "${var.name_prefix}-claims-to-rival-quotes" }
}

resource "aws_ec2_network_insights_path" "to_dev" {
  source           = aws_instance.probe.id
  destination      = aws_instance.server["dev"].id
  destination_port = 8080
  protocol         = "tcp"
  tags             = { Name = "${var.name_prefix}-claims-to-dev" }
}
