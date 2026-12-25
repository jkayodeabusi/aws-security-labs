# What this lab costs

Prices change, so check the pricing pages before you run it. What matters is **what bills while it's idle**.

| Resource | Bills | Notes |
|---|---|---|
| One Fargate Spot task (dev scanner) | per second while it runs | 0.25 vCPU on Arm with a public IPv4 address. It sleeps on weekday nights and at weekends |
| Lambda (letters, and the benchmark) | per request and GB-second | cents at most |
| Cost Explorer API (`bill`) | $0.01 per request | the console pages are free ([pricing](https://aws.amazon.com/aws-cost-management/aws-cost-explorer/pricing/)) |
| CloudWatch alarm on the quota | per month | one alarm |
| AWS Budgets, Cost Anomaly Detection, Cost Categories, tags | no charge | budgets that *act* are charged after the first two ([pricing](https://aws.amazon.com/aws-cost-management/aws-budgets/pricing/)) |
| Compute Optimizer, Cost Optimization Hub, Service Quotas, Well-Architected Tool | no charge | longer metric history in Compute Optimizer is a paid option |
| Counting tokens | no charge | [CountTokens](https://docs.aws.amazon.com/bedrock/latest/userguide/count-tokens.html) doesn't run the model |

**Gate:** `enable_account_settings` is `false`. It switches things on for the whole account. They're free, but ask whoever owns the account.

**Not built, only calculated:** EKS clusters, NAT gateways, load balancers and SageMaker endpoints. They're in `cost/model.json`.

**Tear down the same day:** `python scripts/lab.py cleanup`, then `terraform destroy` with the same `-var`.
