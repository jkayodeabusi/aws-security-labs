output "name" { value = local.name }
output "primary" { value = var.primary }
output "standby" { value = var.standby }
output "record" { value = "claims.${var.domain}" }
output "name_server" { value = aws_route53_zone.claims.name_servers[0] }
output "regions" { value = { for k, r in local.regions : k => { lb = r.lb_arn, dns = r.lb_dns, asg = r.asg, tg = r.tg_arn, zones = r.zones_used, subnets = r.subnets } } }
output "plan" { value = aws_arcregionswitch_plan.claims.arn }
output "experiments" { value = { for k, t in aws_fis_experiment_template.this : k => t.id } }
output "policy" { value = aws_resiliencehub_resiliency_policy.signed.arn }
output "groups" { value = { for k, g in aws_resourcegroups_group.claims : k => g.arn } }
output "aurora" { value = var.enable_aurora_global ? { global = aws_rds_global_cluster.this[0].id, clusters = { (var.primary) = aws_rds_cluster.main[0].arn, (var.standby) = aws_rds_cluster.standby[0].arn }, secret = { (var.primary) = aws_secretsmanager_secret.db[0].arn } } : null }
