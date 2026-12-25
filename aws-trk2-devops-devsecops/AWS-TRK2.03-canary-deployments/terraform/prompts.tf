# AWS AppConfig: the prompt and the model are configuration. A new pair reaches 5% of claims first.
locals {
  prompt_v1 = "Write one plain sentence telling the customer that claim {claim} has a repair estimate of {amount} US dollars."
  prompt_v2 = "You are a claims assistant. In two short, friendly sentences, tell the customer that claim {claim} has a repair estimate of {amount} US dollars and that an adjuster will confirm it."

  prompt_flag = {
    version = "1"
    flags = {
      summary_prompt = {
        name        = "summary_prompt"
        description = "Which prompt and model write the customer's summary"
        attributes = {
          prompt         = { constraints = { type = "string", required = true } }
          prompt_version = { constraints = { type = "string", required = true } }
          model          = { constraints = { type = "string", required = true } }
        }
      }
    }
    values = {
      summary_prompt = {
        _variants = [{
          name            = "current"
          enabled         = true
          attributeValues = { prompt = local.prompt_v1, prompt_version = "v1", model = var.bedrock_model_id }
        }]
      }
    }
  }
}

resource "aws_appconfig_application" "this" {
  name        = local.name
  description = "Halcyon estimate service"
}

resource "aws_iam_role" "appconfig" {
  name               = "${local.name}-appconfig-monitor"
  assume_role_policy = data.aws_iam_policy_document.assume["appconfig"].json
}

resource "aws_iam_role_policy" "appconfig" {
  name   = "read-alarms"
  role   = aws_iam_role.appconfig.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = "cloudwatch:DescribeAlarms", Resource = "*" }] })
}

resource "aws_appconfig_environment" "production" {
  name           = "production"
  application_id = aws_appconfig_application.this.id
  monitor { # the same alarm that guards the code also guards the prompt
    alarm_arn      = aws_cloudwatch_metric_alarm.fn.arn
    alarm_role_arn = aws_iam_role.appconfig.arn
  }
}

resource "aws_appconfig_configuration_profile" "prompts" {
  name           = "prompts"
  application_id = aws_appconfig_application.this.id
  location_uri   = "hosted"
  type           = "AWS.AppConfig.FeatureFlags"
}

resource "aws_appconfig_hosted_configuration_version" "v1" {
  application_id           = aws_appconfig_application.this.id
  configuration_profile_id = aws_appconfig_configuration_profile.prompts.configuration_profile_id
  content_type             = "application/json"
  description              = "Prompt v1 for everyone"
  content                  = jsonencode(local.prompt_flag)
  lifecycle {
    ignore_changes = [content] # AppConfig stores the JSON in its own order; later versions come from lab.py
  }
}

resource "aws_appconfig_deployment_strategy" "steady" {
  name                           = "${local.name}-steady"
  description                    = "Reach all callers over 2 minutes, then watch the alarm for 4"
  deployment_duration_in_minutes = 2
  growth_type                    = "LINEAR"
  growth_factor                  = 50
  final_bake_time_in_minutes     = 4
  replicate_to                   = "NONE"
}

resource "aws_appconfig_deployment_strategy" "first" {
  name                           = "${local.name}-first"
  description                    = "First version only: there's nothing running to protect yet"
  deployment_duration_in_minutes = 0
  growth_factor                  = 100
  final_bake_time_in_minutes     = 0
  replicate_to                   = "NONE"
}

resource "aws_appconfig_deployment" "v1" {
  application_id           = aws_appconfig_application.this.id
  environment_id           = aws_appconfig_environment.production.environment_id
  configuration_profile_id = aws_appconfig_configuration_profile.prompts.configuration_profile_id
  configuration_version    = aws_appconfig_hosted_configuration_version.v1.version_number
  deployment_strategy_id   = aws_appconfig_deployment_strategy.first.id
}
