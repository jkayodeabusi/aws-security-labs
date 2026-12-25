# ---- One zone: ARC may move traffic away by itself when AWS sees a zone in trouble
resource "aws_arczonalshift_zonal_autoshift_configuration" "main" {
  resource_arn           = module.primary.lb_arn
  zonal_autoshift_status = "ENABLED"
  outcome_alarms { # practice runs stop when customers feel them
    alarm_identifier = module.primary.alarm
    type             = "CLOUDWATCH"
  }
}

# ---- One Region: the recovery plan. It's code, it's tested, and it runs from the Region that's still alive.
resource "aws_iam_role" "plan" {
  name               = "${local.name}-plan"
  assume_role_policy = jsonencode({ Version = "2012-10-17", Statement = [{ Effect = "Allow", Action = "sts:AssumeRole", Principal = { Service = "arc-region-switch.amazonaws.com" } }] })
}

resource "aws_iam_role_policy" "plan" {
  name = "scale-and-switch"
  role = aws_iam_role.plan.id
  policy = jsonencode({ Version = "2012-10-17", Statement = [
    { Effect = "Allow", Action = ["autoscaling:DescribeAutoScalingGroups", "elasticloadbalancing:Describe*", "cloudwatch:GetMetricStatistics", "cloudwatch:GetMetricData", "cloudwatch:DescribeAlarms", "iam:SimulatePrincipalPolicy", "arc-region-switch:GetPlan", "arc-region-switch:GetPlanExecution", "arc-region-switch:ListPlanExecutions", "servicequotas:GetServiceQuota", "servicequotas:ListServiceQuotas", "servicequotas:GetRequestedServiceQuotaChange", "servicequotas:RequestServiceQuotaIncrease", "autoscaling:DescribeLaunchConfigurations", "ec2:DescribeInstances", "ec2:DescribeInstanceTypes", "ec2:DescribeLaunchTemplateVersions"], Resource = "*" },
    { Effect = "Allow", Action = "autoscaling:UpdateAutoScalingGroup", Resource = [for r in local.regions : r.asg_arn] },
    { Effect = "Allow", Action = ["route53:ListResourceRecordSets", "route53:GetHostedZone"], Resource = aws_route53_zone.claims.arn },
  ] })
}

resource "aws_arcregionswitch_plan" "claims" {
  name                            = local.name
  description                     = "Claims service: move to another Region"
  execution_role                  = aws_iam_role.plan.arn
  recovery_approach               = "activePassive"
  regions                         = [var.primary, var.standby]
  primary_region                  = var.primary
  recovery_time_objective_minutes = 15

  dynamic "workflow" {
    for_each = sort([var.standby, var.primary]) # there, and back again. Sorted, because AWS returns them sorted
    content {
      workflow_target_action = "activate"
      workflow_target_region = workflow.value
      workflow_description   = "Make ${workflow.value} the one that customers use"
      step {
        name                 = "Grow the servers"
        description          = "As many as the other Region had"
        execution_block_type = "EC2AutoScaling"
        ec2_asg_capacity_increase_config {
          capacity_monitoring_approach = "sampledMaxInLast24Hours"
          target_percent               = 100
          timeout_minutes              = 10
          dynamic "asg" {
            for_each = local.regions
            content { arn = asg.value.asg_arn }
          }
          ungraceful { minimum_success_percentage = 60 }
        }
      }
      step {
        name                 = "Move the customers"
        description          = "Flip the DNS answer"
        execution_block_type = "Route53HealthCheck"
        route53_health_check_config {
          hosted_zone_id  = aws_route53_zone.claims.zone_id
          record_name     = "claims.${var.domain}"
          timeout_minutes = 5
          dynamic "record_set" {
            for_each = local.regions
            content {
              record_set_identifier = record_set.key
              region                = record_set.key
            }
          }
        }
      }
    }
  }
  depends_on = [aws_iam_role_policy.plan]
}

data "aws_arcregionswitch_route53_health_checks" "plan" {
  plan_arn = aws_arcregionswitch_plan.claims.arn
}

# ---- What the regulator signed, as a policy that Resilience Hub can check
resource "aws_resiliencehub_resiliency_policy" "signed" {
  name        = local.name
  description = "Signed by the regulator"
  tier        = "MissionCritical"
  policy {
    software {
      rto = "1h"
      rpo = "5m"
    }
    hardware {
      rto = "5m"
      rpo = "1m"
    }
    az {
      rto = "5m"
      rpo = "1m"
    }
    region {
      rto = "15m"
      rpo = "1m"
    }
  }
}

resource "aws_resourcegroups_group" "claims" {
  for_each = local.regions
  region   = each.key
  name     = "${local.name}-app"
  resource_query {
    query = jsonencode({ ResourceTypeFilters = ["AWS::ElasticLoadBalancingV2::LoadBalancer", "AWS::DynamoDB::Table"], TagFilters = [{ Key = "Episode", Values = ["AWS-TRK2.09"] }] })
  }
}
