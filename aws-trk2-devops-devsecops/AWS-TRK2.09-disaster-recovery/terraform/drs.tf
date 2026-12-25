# ---- Cost gate: enable_drs. One old server that nobody can rebuild from code: copy its disks, all the time.
locals { drs = var.enable_drs ? 1 : 0 }

resource "aws_security_group" "drs" {
  count       = local.drs
  region      = var.standby
  name        = "${local.name}-drs"
  description = "Replication servers"
  vpc_id      = module.standby.vpc
  ingress {
    description = "Disk copies from the old server, encrypted"
    from_port   = 1500
    to_port     = 1500
    protocol    = "tcp"
    cidr_blocks = ["${aws_instance.old[0].public_ip}/32"]
  }
  egress {
    description = "AWS services"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

resource "aws_drs_replication_configuration_template" "this" {
  count                                   = local.drs
  region                                  = var.standby
  depends_on                              = [terraform_data.drs_init]
  associate_default_security_group        = false
  bandwidth_throttling                    = 0
  create_public_ip                        = true
  data_plane_routing                      = "PUBLIC_IP"
  default_large_staging_disk_type         = "GP3"
  ebs_encryption                          = "DEFAULT"
  replication_server_instance_type        = "t3.small"
  replication_servers_security_groups_ids = [aws_security_group.drs[0].id]
  staging_area_subnet_id                  = module.standby.subnets[0]
  staging_area_tags                       = { Name = "${local.name}-staging", Episode = "AWS-TRK2.09" }
  use_dedicated_replication_server        = false
  dynamic "pit_policy" { # snapshots to go back to. The service wants all three kinds
    for_each = [["MINUTE", 10, 60], ["HOUR", 1, 24], ["DAY", 1, 3]]
    content {
      enabled            = true
      units              = pit_policy.value[0]
      interval           = pit_policy.value[1]
      retention_duration = pit_policy.value[2]
      rule_id            = pit_policy.key + 1
    }
  }
}

resource "aws_iam_role" "old" {
  count              = local.drs
  name               = "${local.name}-old-server"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "ec2.amazonaws.com" } }] })
}

resource "aws_iam_role_policy_attachment" "old" {
  for_each   = local.drs == 1 ? toset(["AWSElasticDisasterRecoveryEc2InstancePolicy", "AmazonSSMManagedInstanceCore"]) : []
  role       = aws_iam_role.old[0].name
  policy_arn = each.key == "AmazonSSMManagedInstanceCore" ? "arn:aws:iam::aws:policy/${each.key}" : "arn:aws:iam::aws:policy/service-role/${each.key}"
}

resource "aws_iam_instance_profile" "old" {
  count = local.drs
  name  = "${local.name}-old-server"
  role  = aws_iam_role.old[0].name
}

resource "aws_security_group" "old" {
  count       = local.drs
  name        = "${local.name}-old-server"
  description = "Nothing comes in"
  vpc_id      = module.primary.vpc
  egress {
    description = "AWS services, and the replication server"
    from_port   = 0
    to_port     = 0
    protocol    = "-1"
    cidr_blocks = ["0.0.0.0/0"]
  }
}

data "aws_ssm_parameter" "x86" {
  name = "/aws/service/ami-amazon-linux-latest/al2023-ami-kernel-6.1-x86_64"
}

resource "aws_instance" "old" {
  count                  = local.drs
  ami                    = data.aws_ssm_parameter.x86.value
  instance_type          = "t3.small"
  subnet_id              = module.primary.subnets[1]
  vpc_security_group_ids = [aws_security_group.old[0].id]
  iam_instance_profile   = aws_iam_instance_profile.old[0].name
  metadata_options { http_tokens = "required" }
  root_block_device { encrypted = true }
  user_data = "#!/bin/bash\necho 'The policy archive, 1998 to 2014. Nobody has the installer.' > /opt/archive.txt\n"
  tags      = { Name = "${local.name}-old-server" }
}

output "old_server" { value = var.enable_drs ? aws_instance.old[0].id : null }

# ---- The service works with six roles of its own. The console makes them for you; in code you see them.
locals {
  drs_roles = var.enable_drs ? {
    Agent                             = { service = "drs", identity = "s-*", policies = ["service-role/AWSElasticDisasterRecoveryAgentPolicy"] }
    Failback                          = { service = "drs", identity = "i-*", policies = ["service-role/AWSElasticDisasterRecoveryFailbackPolicy"] }
    ConversionServer                  = { service = "ec2", identity = "", policies = ["service-role/AWSElasticDisasterRecoveryConversionServerPolicy"] }
    RecoveryInstance                  = { service = "ec2", identity = "", policies = ["service-role/AWSElasticDisasterRecoveryRecoveryInstancePolicy"] }
    ReplicationServer                 = { service = "ec2", identity = "", policies = ["service-role/AWSElasticDisasterRecoveryReplicationServerPolicy"] }
    RecoveryInstanceWithLaunchActions = { service = "ec2", identity = "", policies = ["service-role/AWSElasticDisasterRecoveryRecoveryInstancePolicy", "AmazonSSMManagedInstanceCore"] }
  } : {}
}

resource "aws_iam_role" "drs" {
  for_each = local.drs_roles
  name     = "AWSElasticDisasterRecovery${each.key}Role"
  path     = "/service-role/"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [merge(
    { Effect = "Allow", Principal = { Service = "${each.value.service}.amazonaws.com" }, Action = each.value.service == "drs" ? ["sts:AssumeRole", "sts:SetSourceIdentity"] : ["sts:AssumeRole"] },
    each.value.service == "drs" ? { Condition = { StringLike = { "sts:SourceIdentity" = each.value.identity, "aws:SourceAccount" = local.account } } } : {}
  )] })
}

resource "aws_iam_role_policy_attachment" "drs" {
  for_each   = merge([for r, v in local.drs_roles : { for p in v.policies : "${r}/${basename(p)}" => { role = r, policy = p } }]...)
  role       = aws_iam_role.drs[each.value.role].name
  policy_arn = "arn:aws:iam::aws:policy/${each.value.policy}"
}

resource "terraform_data" "drs_init" {
  count      = local.drs
  depends_on = [aws_iam_role_policy_attachment.drs]
  provisioner "local-exec" {
    command = "python ${path.module}/../scripts/drs_init.py ${var.standby}"
  }
}
