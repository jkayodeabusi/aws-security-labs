# AWS-TRK1.01: what this lab costs

Rates are US East (N. Virginia) from the AWS pricing pages, read on 2026-12-13. Prices change, so check the [AWS Pricing Calculator](https://calculator.aws/) for your region before you deploy, and set a budget alert.

## Default deployment (`terraform apply` with no options)
| Item | Rate | ≈ per hour | Notes |
|---|---|---|---|
| 2 interface endpoints × 2 AZs (4 ENIs) | $0.01 per ENI-hour + $0.01/GB | **$0.04** | The main running cost. `az_count = 2` is the minimum. |
| S3 gateway endpoint | free | $0 | |
| VPC IPAM, Advanced tier | $0.00027 per active IP-hour | < $0.01 | The Free tier cannot create private-scope pools, so the lab needs Advanced |
| Reachability Analyzer | $0.10 per analysis | n/a | 2 at apply, plus 2 each time you run `verify.sh` |
| VPC Flow Logs → CloudWatch Logs | vended-log ingestion per GB | cents | A few MB during the lab |
| S3 Vectors | $0.06/GB-month storage, $0.20/GB PUT, $2.50 per million queries | < $0.01 | Four documents |
| Bedrock: embeddings + answers | per token | cents | Check the Bedrock pricing page for Titan Text Embeddings V2 and your generation model |
| Lambda, S3, CloudWatch Logs | per use | < $0.01 | |

**Rule of thumb:** about **$1 a day**, plus $0.20 per verify run (two analyses). Tear it down the same day.

## Optional switches
| Switch | Adds | ≈ per hour |
|---|---|---|
| `legacy_open_egress = true` | 1 NAT gateway ($0.045/h + $0.045/GB) + 1 public IPv4 ($0.005/h) | $0.05 |
| `enable_partner_privatelink = true` | Internal ALB ($0.0225/h + LCU), internal NLB ($0.0225/h + NLCU), 2 consumer endpoint ENIs ($0.02/h) | $0.07 |
| `enable_traffic_mirroring = true` | 2 × `m6i.large`, 3 SSM endpoints × 2 AZs ($0.06/h), 1 mirror session | about $0.30 (check the EC2 price for your type) |
| `enable_bedrock_invocation_logging = true` | CloudWatch Logs ingestion of prompt text | cents |
| `enable_vpc_block_public_access = true` | no charge | $0 |

## Clean up
`scripts/teardown.sh`. Lambda's VPC network interfaces can take 20–40 minutes to release, so let the destroy finish.
