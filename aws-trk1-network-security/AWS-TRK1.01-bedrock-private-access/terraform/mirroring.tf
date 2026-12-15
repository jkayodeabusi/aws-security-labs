# ---------------------------------------------------------------------------
# OPTIONAL (enable_traffic_mirroring): copy the claims worker's packets to a sensor.
# The lesson on screen: mirroring shows WHO talked to WHOM and WHEN. With TLS it can't show WHAT.
# ---------------------------------------------------------------------------
data "aws_ssm_parameter" "al2023" {
  count = var.enable_traffic_mirroring ? 1 : 0
  name  = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-default-x86_64"
}

data "aws_iam_policy_document" "ec2_trust" {
  statement {
    actions = ["sts:AssumeRole"]
    principals {
      type        = "Service"
      identifiers = ["ec2.amazonaws.com"]
    }
  }
}

resource "aws_iam_role" "mirror_instances" {
  count              = var.enable_traffic_mirroring ? 1 : 0
  name               = "${local.name}-mirror-instances"
  assume_role_policy = data.aws_iam_policy_document.ec2_trust.json
}

resource "aws_iam_role_policy_attachment" "mirror_ssm" {
  count      = var.enable_traffic_mirroring ? 1 : 0
  role       = aws_iam_role.mirror_instances[0].name
  policy_arn = "arn:${local.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "mirror_instances" {
  count = var.enable_traffic_mirroring ? 1 : 0
  name  = "${local.name}-mirror-instances"
  role  = aws_iam_role.mirror_instances[0].name
}

resource "aws_security_group" "sensor" {
  count       = var.enable_traffic_mirroring ? 1 : 0
  name        = "${local.name}-sensor"
  description = "Mirror sensor: VXLAN (UDP 4789) from the VPC"
  vpc_id      = aws_vpc.halcyon.id
}

resource "aws_vpc_security_group_ingress_rule" "sensor_vxlan" {
  count             = var.enable_traffic_mirroring ? 1 : 0
  security_group_id = aws_security_group.sensor[0].id
  ip_protocol       = "udp"
  from_port         = 4789
  to_port           = 4789
  cidr_ipv4         = local.vpc_cidr
}

resource "aws_vpc_security_group_egress_rule" "sensor_to_endpoints" {
  count                        = var.enable_traffic_mirroring ? 1 : 0
  security_group_id            = aws_security_group.sensor[0].id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.endpoints.id
}

resource "aws_vpc_security_group_egress_rule" "sensor_to_s3" {
  count             = var.enable_traffic_mirroring ? 1 : 0
  security_group_id = aws_security_group.sensor[0].id
  ip_protocol       = "tcp"
  from_port         = 443
  to_port           = 443
  prefix_list_id    = aws_vpc_endpoint.s3.prefix_list_id
}

resource "aws_vpc_security_group_ingress_rule" "endpoints_from_sensor" {
  count                        = var.enable_traffic_mirroring ? 1 : 0
  security_group_id            = aws_security_group.endpoints.id
  ip_protocol                  = "tcp"
  from_port                    = 443
  to_port                      = 443
  referenced_security_group_id = aws_security_group.sensor[0].id
}

# The claims worker calls the Bedrock endpoint every 10 seconds, so there is traffic to mirror.
resource "aws_instance" "worker" {
  count                  = var.enable_traffic_mirroring ? 1 : 0
  ami                    = data.aws_ssm_parameter.al2023[0].value
  instance_type          = var.mirror_instance_type
  subnet_id              = aws_subnet.app[0].id
  vpc_security_group_ids = [aws_security_group.app.id]
  iam_instance_profile   = aws_iam_instance_profile.mirror_instances[0].name
  metadata_options {
    http_tokens = "required"
  }
  user_data  = <<-EOT
    #!/bin/bash
    cat >/usr/local/bin/heartbeat.sh <<'EOS'
    #!/bin/bash
    while true; do
      curl -s -o /dev/null -w "%%{http_code}\n" https://bedrock-runtime.${var.region}.amazonaws.com/ || true
      sleep 10
    done
    EOS
    chmod +x /usr/local/bin/heartbeat.sh
    nohup /usr/local/bin/heartbeat.sh >/var/log/heartbeat.log 2>&1 &
  EOT
  tags       = { Name = "${local.name}-claims-worker" }
  depends_on = [aws_vpc_endpoint.ssm, aws_vpc_endpoint.bedrock_runtime]
}

resource "aws_instance" "sensor" {
  count                  = var.enable_traffic_mirroring ? 1 : 0
  ami                    = data.aws_ssm_parameter.al2023[0].value
  instance_type          = var.mirror_instance_type
  subnet_id              = aws_subnet.app[0].id
  vpc_security_group_ids = [aws_security_group.sensor[0].id]
  iam_instance_profile   = aws_iam_instance_profile.mirror_instances[0].name
  metadata_options {
    http_tokens = "required"
  }
  user_data  = <<-EOT
    #!/bin/bash
    dnf install -y tcpdump || echo "tcpdump install failed: check the S3 endpoint policy allows the AL2023 repo bucket" >/var/log/sensor-setup.log
  EOT
  tags       = { Name = "${local.name}-mirror-sensor" }
  depends_on = [aws_vpc_endpoint.ssm, aws_vpc_endpoint.s3]
}

resource "aws_ec2_traffic_mirror_target" "sensor" {
  count                = var.enable_traffic_mirroring ? 1 : 0
  network_interface_id = aws_instance.sensor[0].primary_network_interface_id
  description          = "Halcyon mirror sensor"
}

resource "aws_ec2_traffic_mirror_filter" "https" {
  count       = var.enable_traffic_mirroring ? 1 : 0
  description = "Mirror HTTPS both ways"
}

resource "aws_ec2_traffic_mirror_filter_rule" "https" {
  for_each                 = var.enable_traffic_mirroring ? { ingress = 100, egress = 100 } : {}
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.https[0].id
  traffic_direction        = each.key
  rule_number              = each.value
  rule_action              = "accept"
  protocol                 = 6
  source_cidr_block        = "0.0.0.0/0"
  destination_cidr_block   = "0.0.0.0/0"
}

resource "aws_ec2_traffic_mirror_session" "worker" {
  count                    = var.enable_traffic_mirroring ? 1 : 0
  network_interface_id     = aws_instance.worker[0].primary_network_interface_id
  traffic_mirror_target_id = aws_ec2_traffic_mirror_target.sensor[0].id
  traffic_mirror_filter_id = aws_ec2_traffic_mirror_filter.https[0].id
  session_number           = 1
  description              = "claims worker -> sensor"
}
