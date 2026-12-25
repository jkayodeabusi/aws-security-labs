# ---- the runbooks
resource "aws_ssm_document" "runbook" {
  for_each        = toset(["close-door", "restore-setting"])
  name            = "${local.name}-${each.key}"
  document_type   = "Automation"
  document_format = "YAML"
  content         = file("${path.module}/../runbooks/${each.key}.yaml")
}

# ---- way 1, seconds: the API call itself starts the runbook (CloudTrail > EventBridge > Automation)
resource "aws_cloudwatch_event_rule" "door" {
  name        = "${local.name}-door-opened"
  description = "Someone changed what may enter the production group"
  event_pattern = jsonencode({
    source = ["aws.ec2"], detail-type = ["AWS API Call via CloudTrail"]
    detail = { eventSource = ["ec2.amazonaws.com"], eventName = ["AuthorizeSecurityGroupIngress"], requestParameters = { groupId = [aws_security_group.production.id] }, errorCode = [{ exists = false }] }
  })
}

resource "aws_cloudwatch_event_target" "door" {
  rule     = aws_cloudwatch_event_rule.door.name
  arn      = "${local.docs}/${aws_ssm_document.runbook["close-door"].name}:$DEFAULT"
  role_arn = aws_iam_role.this["events"].arn
  input_transformer {
    input_paths    = { group = "$.detail.requestParameters.groupId", who = "$.detail.userIdentity.arn" }
    input_template = "{\"GroupId\":[<group>],\"OpenedBy\":[<who>],\"AutomationAssumeRole\":[\"${aws_iam_role.this["runbook"].arn}\"]}"
  }
}

# ---- way 2, minutes: AWS Config checks the state, whoever or whatever changed it, and starts the same runbook
resource "aws_s3_bucket" "config" {
  bucket        = "${local.name}-config-${random_id.suffix.hex}"
  force_destroy = true
}

resource "aws_s3_bucket_public_access_block" "config" {
  bucket                  = aws_s3_bucket.config.id
  block_public_acls       = true
  block_public_policy     = true
  ignore_public_acls      = true
  restrict_public_buckets = true
}

resource "aws_config_configuration_recorder" "this" {
  name     = local.name
  role_arn = aws_iam_role.this["config"].arn
  recording_group {
    all_supported  = false
    resource_types = ["AWS::EC2::SecurityGroup"] # one type, so the recorder costs cents
  }
}

resource "aws_config_delivery_channel" "this" {
  name           = local.name
  s3_bucket_name = aws_s3_bucket.config.id
  depends_on     = [aws_config_configuration_recorder.this]
}

resource "aws_config_configuration_recorder_status" "this" {
  name       = aws_config_configuration_recorder.this.name
  is_enabled = true
  depends_on = [aws_config_delivery_channel.this]
}

resource "aws_config_config_rule" "ssh" {
  name        = "${local.name}-no-ssh-from-anywhere"
  description = "Port 22 is never open to the whole internet"
  source {
    owner             = "AWS"
    source_identifier = "INCOMING_SSH_DISABLED"
  }
  scope {
    compliance_resource_id    = aws_security_group.production.id
    compliance_resource_types = ["AWS::EC2::SecurityGroup"]
  }
  depends_on = [aws_config_configuration_recorder_status.this]
}

resource "aws_config_remediation_configuration" "ssh" {
  config_rule_name           = aws_config_config_rule.ssh.name
  target_type                = "SSM_DOCUMENT"
  target_id                  = aws_ssm_document.runbook["close-door"].name
  automatic                  = true
  maximum_automatic_attempts = 3
  retry_attempt_seconds      = 60
  parameter {
    name           = "GroupId"
    resource_value = "RESOURCE_ID"
  }
  parameter {
    name         = "AutomationAssumeRole"
    static_value = aws_iam_role.this["runbook"].arn
  }
}

# ---- 300 alerts a night: a queue, a filter, and one OpsItem per cause
resource "aws_sqs_queue" "alerts" {
  name                       = "${local.name}-alerts"
  visibility_timeout_seconds = 120
}

resource "aws_pipes_pipe" "alerts" {
  name     = "${local.name}-alerts"
  role_arn = aws_iam_role.this["pipe"].arn
  source   = aws_sqs_queue.alerts.arn
  target   = aws_lambda_function.this["open-item"].arn
  source_parameters {
    filter_criteria {
      filter {
        pattern = jsonencode({ body = { severity = ["high", "critical"] } })
      }
    }
    sqs_queue_parameters {
      batch_size                         = 10
      maximum_batching_window_in_seconds = 2
    }
  }
  depends_on = [aws_iam_role_policy.this]
}

# ---- Scheduler: a customer every minute, so a broken lookup is noticed at night too
resource "aws_scheduler_schedule" "traffic" {
  name                = "${local.name}-traffic"
  schedule_expression = "rate(1 minute)"
  flexible_time_window { mode = "OFF" }
  target {
    arn      = aws_lambda_function.this["lookup"].arn
    role_arn = aws_iam_role.this["scheduler"].arn
    input    = jsonencode({ claim = "H-1001" })
    retry_policy { maximum_retry_attempts = 0 }
  }
}

# ---- Patch Manager and State Manager
resource "aws_ssm_patch_baseline" "servers" {
  name             = local.name
  description      = "Security fixes, critical and important, one week after release"
  operating_system = "AMAZON_LINUX_2023"
  approval_rule {
    approve_after_days = 7
    compliance_level   = "CRITICAL"
    patch_filter {
      key    = "CLASSIFICATION"
      values = ["Security"]
    }
    patch_filter {
      key    = "SEVERITY"
      values = ["Critical", "Important"]
    }
  }
}

resource "aws_ssm_patch_group" "servers" {
  baseline_id = aws_ssm_patch_baseline.servers.id
  patch_group = local.name
}

resource "aws_ssm_association" "this" {
  for_each = {
    scan-patches = { doc = "AWS-RunPatchBaseline", every = "cron(0 2 ? * * *)", with = { Operation = "Scan" } }
    inventory    = { doc = "AWS-GatherSoftwareInventory", every = "rate(12 hours)", with = {} }
  }
  association_name    = "${local.name}-${each.key}"
  name                = each.value.doc
  schedule_expression = each.value.every
  parameters          = each.value.with
  targets {
    key    = "tag:PatchGroup"
    values = [local.name]
  }
  depends_on = [aws_ssm_patch_group.servers]
}
