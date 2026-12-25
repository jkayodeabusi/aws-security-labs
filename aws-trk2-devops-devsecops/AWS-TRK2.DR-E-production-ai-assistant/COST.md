# What this lab costs

Prices change, so check the pricing pages before you run it. What matters is **what bills while it's idle**. This lab bills by the hour even when nobody asks anything.

| Resource | Bills | Notes |
|---|---|---|
| 3 Fargate tasks, 4 vCPU and 8 GB each | per second | about 20 cents an hour each ([pricing](https://aws.amazon.com/fargate/pricing/)) |
| 5 interface endpoints in 2 zones | per hour, each zone | about 10 cents an hour together ([pricing](https://aws.amazon.com/privatelink/pricing/)) |
| Application Load Balancer | per hour and per use | |
| Bedrock Guardrails | per 1,000 text units | cents for a whole benchmark ([pricing](https://aws.amazon.com/bedrock/pricing/)) |
| S3 Vectors, CloudWatch Logs, CodeBuild, ECR | per use | small for one run |
| Fault Injection Service | per action-minute | two short experiments |
| S3 gateway endpoint, Well-Architected Tool | no charge | |

**A full month**, if you forgot it: about $161 for the demo and $378 for the full version.

**Cost gate:** `profiles = ["full"]` or `["minimal"]` builds only one of them.

**Tear down the same day:** `python scripts/lab.py cleanup`, then `terraform destroy`.

**In production, not here:** HTTPS with a certificate, a sign-in for customers, a web application firewall, and hosted models with a quota. They cost more, and they aren't what this lab measures.
