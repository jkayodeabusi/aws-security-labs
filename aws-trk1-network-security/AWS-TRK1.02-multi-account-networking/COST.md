# AWS-TRK1.02: what this lab costs

Rates are US East (N. Virginia) examples from the AWS pricing pages, searched on 2026-12-14. Prices change: check the [AWS Pricing Calculator](https://calculator.aws/) for your Region, and set a budget alert.

## Default deployment (`terraform apply` with no options except the default Service Connect)
| Item | Rate | ≈ per hour | Notes |
|---|---|---|---|
| Transit Gateway: 4 VPC attachments | ~$0.05 per attachment-hour + $0.02/GB | **$0.20** | The main running cost. No charge for the hub itself |
| VPC Lattice: 4 services | ~$0.025 per service-hour + $0.025/GB; first 300,000 requests/hour free | **$0.10** | |
| EC2: 4 × `t4g.nano` | ~$0.0042/hour each | $0.02 | Three test servers and the claims probe |
| Fargate: 2 tasks (0.25 vCPU, 0.5 GB, ARM) + 2 public IPv4 | per vCPU-hour and GB-hour; $0.005/hour per IPv4 | $0.03 | Service Connect demo (`enable_service_connect`), in the shared VPC |
| Reachability Analyzer | $0.10 per analysis | n/a | 2 per verify run |
| Lambda, CloudWatch Logs, Cloud Map, RAM | per use | < $0.01 | RAM is free |

**Rule of thumb:** about **$0.35 an hour (≈ $8.50 a day)**, plus $0.20 per verify run. Tear it down the same day.

## Optional switches
| Switch | Adds | ≈ per hour |
|---|---|---|
| `enable_cloud_wan = true` | $0.50 per core network edge-hour (2 edges by default), VPC attachments (hourly, per Region: check the Cloud WAN page), $0.02/GB | **about $1.30** |
| `cloudwan_regions` + `"eu-west-1"` | one more edge | +$0.50 |
| `stress_mistag = true` | replaces dev's attachment with a pending one | no extra |
| `enable_flow_monitor = true` | NAT gateway ($0.045/h + $0.045/GB) + 1 public IPv4 ($0.005/h) + Flow Monitor (per monitored resource + vended metrics: check the CloudWatch pricing page) | about $0.05 + Flow Monitor |
| `enable_service_connect = false` | removes the Fargate tasks | −$0.03 |

## What the test deploy cost (2026-12-14)
About 3.5 hours of the default lab, 1 hour with Cloud WAN (40 minutes of it creating), 13 Reachability Analyzer runs ($1.30), and a few minutes of the NAT gateway. Check Cost Explorer a day later for the real total: billing data runs about a day behind.

## Clean up
`scripts/teardown.sh`. If it stops on a VPC Lattice target-group detach error, run it again. Let the destroy finish: Cloud WAN and Lambda's VPC network interfaces can each take 20+ minutes.
