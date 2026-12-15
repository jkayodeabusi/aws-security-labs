# Cost · AWS-TRK1.05

US East (N. Virginia) list prices from the AWS pricing pages, checked on 2026-12-14. Check them again before you deploy.

| Line | Rate | In this lab | Per hour |
|---|---|---|---|
| AWS Network Firewall endpoint (`enable_door2`) | $0.395 per endpoint-hour + $0.065/GB processed | 1 endpoint, 1 AZ | ≈ $0.40 |
| NAT gateway | hourly and per-GB charges are **waived** for traffic that passes through both the NAT gateway and Network Firewall | 1 | ≈ $0 (check your bill) |
| Transit Gateway attachments | about $0.05 per attachment-hour, partial hours billed as full | 2 | ≈ $0.10 |
| Public IPv4 | $0.005/hour each | NAT EIP (+ bypass EIP in the stress test) | ≈ $0.01 |
| AWS WAF | until 31 January 2027: web ACL $5/month, rule $1/month (prorated hourly), $0.60 per million requests. **From 1 February 2027** the web ACL and rule charges go; you pay per protected resource-hour (reported as about $0.01) + $0.60 per million requests + a premium rate for requests that premium rule groups such as Bot Control inspect | 2 web ACLs (2 protected resources), 6 rules | ≈ $0.02 |
| WAF Bot Control (Common) | $10/month (prorated) + $1 per million requests after the first 10 million | 1 | ≈ $0.014 |
| Route 53 Resolver DNS Firewall | $0.60 per million queries + $0.0005 per domain per month | a few hundred queries | ≈ $0 |
| Network Access Analyzer | $0.002 per network interface analysed | 1–2 per run | ≈ $0 |
| Gateway Load Balancer option (`enable_gwlb_appliance`) | GWLB $0.0125/h + $0.004 per GLCU; endpoint $0.01/h + $0.0035/GB | 1 + 1 | ≈ $0.03 |
| EC2 t4g.micro | about $0.0084/hour | notebook (+ appliance) | ≈ $0.02 |
| AWS Network Security Manager (`scripts/nsm.py run`) | an hourly charge per account per Region where NSM policies exist (AWS's example: $0.35) + a charge per protected resource-hour (example: $0.004); the firewall itself (WAF) is billed separately | while its resources exist | ≈ $0.35 |
| CloudFront, API Gateway, Lambda, Firehose, S3, CloudWatch | per request / per GB | a few thousand requests | < $0.05 |

**Total: about $0.60 an hour with both doors (and $0.35 more while the NSM step runs).**

Off on purpose:
- **AWS Shield Advanced: never in this lab.** $3,000 a month with a **one-year commitment**. The variable `enable_shield_advanced` exists only so the decision is explicit; Terraform refuses `true`. Shield Standard is on automatically and free.
- **AWS Firewall Manager:** $100 per policy per Region per month (not stated as prorated), plus AWS Config, and it needs AWS Organizations. It's a console walkthrough in [console-guide.md](console-guide.md).

Run `scripts/teardown.sh` the same day.
