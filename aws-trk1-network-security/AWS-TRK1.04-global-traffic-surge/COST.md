# Cost · AWS-TRK1.04

US list prices from the AWS pricing pages, checked on 2026-12-14. Check them again before you deploy.

> **Quotas aren't cost, but they decide whether the test works.** Raising Lambda concurrency is free. With the default of 10 in a new account, the surge test fails on throttles, not on the network.

| Line | Rate | In this lab | Per hour |
|---|---|---|---|
| Application Load Balancer | about $0.0225/hour + LCUs | 1 per Region | ≈ $0.045 |
| Network Load Balancer | about $0.0225/hour + NLCUs | 1 per Region | ≈ $0.045 |
| Public IPv4 addresses | $0.005/hour each | ALBs and NLBs (2 each per Region), NLB static IPs with the network monitor | ≈ $0.04–0.05 |
| Global Accelerator (`enable_global_accelerator`) | $0.025 per accelerator-hour, partial hours billed, plus a data-transfer premium per GB | 1 | $0.025 |
| Route 53 health checks | $0.50/month basic + $1.00/month per optional feature (HTTPS, fast interval), prorated | 2 checks, 2 options each | < $0.01 |
| Route 53 hosted zone | $0.50/month; **free if deleted within 12 hours** | 1 | $0 |
| KMS key for DNSSEC (`enable_dnssec`) | $1/month, prorated hourly; **no charge while pending deletion** | 1 | < $0.01 |
| Internet Monitor (`enable_internet_monitor`) | $0.01 per monitored resource per hour; first 100 city-networks included | 1 distribution | $0.01 |
| Network Synthetic Monitor (`enable_network_monitor`) | per monitored resource per hour plus 3 vended metrics per probe; check the CloudWatch pricing page | 1 probe | ≈ $0.10 |
| CloudFront, API Gateway, Lambda, DynamoDB on-demand, S3, Rekognition | per request; Rekognition DetectLabels $0.001 per image (free tier 1,000 a month for 12 months) | a few hundred requests | < $0.05 |
| Bedrock (if the account has quota) | per token | a few short answers | < $0.01 |

**Total: about $0.35 an hour with every option on, about $0.20 without Global Accelerator and the monitors.**

Not in the lab, on purpose:
- **A registered domain.** DNSSEC is shown on the zone's own name servers; making it public needs a domain you own and the DS record at your registrar.
- **Rekognition Custom Labels.** Inference is billed per hour while the model is running; [console-guide.md](console-guide.md) shows the training and the start/stop.

Run `scripts/teardown.sh` the same day.
