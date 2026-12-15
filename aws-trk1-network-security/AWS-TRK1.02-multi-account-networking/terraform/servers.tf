# Small test servers (python http.server on 8080) and the claims probe.
#   rival_quotes  reached over the Transit Gateway (IP routing)
#   dev           should NOT be reachable from prod (segments)
#   rival_policy  in the overlapping 10.40.0.0/16 VPC, reached only through VPC Lattice
#   probe         in claims: the source for Reachability Analyzer, and steady traffic for Flow Monitor

locals {
  servers = {
    rival_quotes = { vpc = "rival_quotes", service = "rival quotes service" }
    dev          = { vpc = "dev", service = "Halcyon dev claims API" }
    rival_policy = { vpc = "rival_policy", service = "rival policy service" }
  }
}

resource "aws_security_group" "server" {
  for_each    = local.servers
  name        = "${var.name_prefix}-${each.key}-server"
  description = "Test server on 8080"
  vpc_id      = aws_vpc.this[each.value.vpc].id
  tags        = { Name = "${var.name_prefix}-${each.key}-server" }
}

# The quotes and dev servers accept the claims range. So if dev can't be reached, it's the ROUTING that stops
# it (the segment), not this security group.
resource "aws_vpc_security_group_ingress_rule" "server_from_claims" {
  for_each          = { for k, v in local.servers : k => v if k != "rival_policy" }
  security_group_id = aws_security_group.server[each.key].id
  cidr_ipv4         = local.vpcs.claims.cidr
  from_port         = 8080
  to_port           = 8080
  ip_protocol       = "tcp"
  description       = "claims VPC"
}

# The policy server only accepts VPC Lattice (169.254.171.0/24, by managed prefix list).
resource "aws_vpc_security_group_ingress_rule" "policy_from_lattice" {
  security_group_id = aws_security_group.server["rival_policy"].id
  prefix_list_id    = data.aws_ec2_managed_prefix_list.lattice.id
  from_port         = 8080
  to_port           = 8080
  ip_protocol       = "tcp"
  description       = "VPC Lattice data plane"
}

resource "aws_vpc_security_group_egress_rule" "server_out" {
  for_each          = local.servers
  security_group_id = aws_security_group.server[each.key].id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
  description       = "replies (there is no route out of the group anyway)"
}

resource "aws_instance" "server" {
  for_each                    = local.servers
  ami                         = data.aws_ssm_parameter.al2023.value
  instance_type               = var.instance_type
  subnet_id                   = aws_subnet.this["${each.value.vpc}-0"].id
  vpc_security_group_ids      = [aws_security_group.server[each.key].id]
  associate_public_ip_address = false
  metadata_options { http_tokens = "required" }
  user_data_replace_on_change = true
  user_data                   = <<-EOT
    #!/bin/bash
    mkdir -p /srv/www
    echo '{"service":"${each.value.service}","vpc":"${each.value.vpc}","vpc_range":"${local.vpcs[each.value.vpc].cidr}"}' > /srv/www/index.html
    cat > /etc/systemd/system/web.service <<'UNIT'
    [Unit]
    Description=test web server
    After=network.target
    [Service]
    ExecStart=/usr/bin/python3 -m http.server 8080 --directory /srv/www
    Restart=always
    [Install]
    WantedBy=multi-user.target
    UNIT
    systemctl daemon-reload
    systemctl enable --now web
  EOT
  tags                        = { Name = "${var.name_prefix}-${each.key}-server" }
}

# ---------------------------------------------------------------- the claims probe
resource "aws_iam_role" "probe" {
  name = "${var.name_prefix}-probe"
  assume_role_policy = jsonencode({
    Version   = "2012-10-17"
    Statement = [{ Effect = "Allow", Principal = { Service = "ec2.amazonaws.com" }, Action = "sts:AssumeRole" }]
  })
}

resource "aws_iam_role_policy_attachment" "probe_ssm" {
  role       = aws_iam_role.probe.name
  policy_arn = "arn:${data.aws_partition.p.partition}:iam::aws:policy/AmazonSSMManagedInstanceCore"
}

resource "aws_iam_instance_profile" "probe" {
  name = "${var.name_prefix}-probe"
  role = aws_iam_role.probe.name
}

resource "aws_security_group" "probe" {
  name        = "${var.name_prefix}-probe"
  description = "Claims probe: outbound only"
  vpc_id      = aws_vpc.this["claims"].id
  tags        = { Name = "${var.name_prefix}-probe" }
}

resource "aws_vpc_security_group_egress_rule" "probe_out" {
  security_group_id = aws_security_group.probe.id
  cidr_ipv4         = "0.0.0.0/0"
  ip_protocol       = "-1"
  description       = "the routes decide where this can go"
}

resource "aws_instance" "probe" {
  ami = data.aws_ssm_parameter.al2023.value
  # The Flow Monitor agent install (dnf) is killed for memory on a 0.5 GiB nano, so the probe gets 1 GiB when it's on.
  instance_type               = local.fm == 1 && var.instance_type == "t4g.nano" ? "t4g.micro" : var.instance_type
  subnet_id                   = aws_subnet.this["claims-0"].id
  vpc_security_group_ids      = [aws_security_group.probe.id]
  iam_instance_profile        = aws_iam_instance_profile.probe.name
  associate_public_ip_address = false
  metadata_options { http_tokens = "required" }
  user_data_replace_on_change = true
  # Steady cross-company traffic every 10 s: quotes (should work) and dev (should not). Flow Monitor reads these flows.
  user_data = <<-EOT
    #!/bin/bash
    cat > /usr/local/bin/probe.sh <<'SH'
    #!/bin/bash
    while true; do
      curl -s -m 3 -o /dev/null http://${aws_instance.server["rival_quotes"].private_ip}:8080/
      curl -s -m 3 -o /dev/null http://${aws_instance.server["dev"].private_ip}:8080/
      sleep 10
    done
    SH
    chmod +x /usr/local/bin/probe.sh
    cat > /etc/systemd/system/probe.service <<'UNIT'
    [Unit]
    Description=cross-company probe traffic
    After=network.target
    [Service]
    ExecStart=/usr/local/bin/probe.sh
    Restart=always
    [Install]
    WantedBy=multi-user.target
    UNIT
    systemctl daemon-reload
    systemctl enable --now probe
  EOT
  tags      = { Name = "${var.name_prefix}-claims-probe" }
}
