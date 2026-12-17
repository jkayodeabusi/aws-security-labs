# One StackSet rolls the baseline to every account in the workloads OU, and to any account added later.
resource "aws_cloudformation_stack_set" "baseline" {
  name             = "halcyon-trk202-baseline"
  description      = "AWS-TRK2.02: Guard Hook + developer and deploy roles"
  permission_model = "SERVICE_MANAGED"
  capabilities     = ["CAPABILITY_NAMED_IAM"]
  template_body    = file("${path.module}/../baseline/baseline.yaml")

  auto_deployment {
    enabled                          = true
    retain_stacks_on_account_removal = false
  }

  operation_preferences {
    failure_tolerance_count = 0
    max_concurrent_count    = 2
  }

  parameters = {
    RulesBucket         = aws_s3_bucket.rules.id
    RulesKey            = aws_s3_object.rules.key
    GovernanceAccountId = data.aws_caller_identity.me.account_id
    HookFailureMode     = var.hook_failure_mode
  }

  lifecycle {
    ignore_changes = [administration_role_arn]
  }
}

resource "aws_cloudformation_stack_set_instance" "workloads" {
  stack_set_name            = aws_cloudformation_stack_set.baseline.name
  stack_set_instance_region = var.region
  deployment_targets {
    organizational_unit_ids = [var.workloads_ou_id]
  }
  retain_stack = false
  depends_on   = [aws_s3_bucket_policy.rules, aws_s3_object.rules]
}

locals {
  developer_role_arn = "arn:aws:iam::${var.dev_account_id}:role/halcyon-trk202-developer"
  deploy_role_arn    = "arn:aws:iam::${var.dev_account_id}:role/halcyon-trk202-cfn-deploy"
}
