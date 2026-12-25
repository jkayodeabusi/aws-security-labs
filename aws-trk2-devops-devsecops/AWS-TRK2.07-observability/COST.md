# What this lab costs

Prices change, so check the pricing pages before you run it. What matters is **what bills while it's idle**.

| Resource | Bills | Notes |
|---|---|---|
| Fargate task, 4 vCPU and 8 GB | per second, while it runs | the biggest part: the model runs inside it ([pricing](https://aws.amazon.com/fargate/pricing/)) |
| Application Load Balancer | per hour | plus public IPv4 addresses |
| CloudWatch Synthetics canary | per run | one run every 2 minutes = 720 a day |
| Application Signals, RUM, Logs, alarm | per use | small for one run ([pricing](https://aws.amazon.com/cloudwatch/pricing/)) |
| Managed Prometheus | per sample and per query | one small server is measured ([pricing](https://aws.amazon.com/prometheus/pricing/)) |
| X-Ray | per trace recorded, after a monthly free amount | see `python scripts/lab.py cost` ([pricing](https://aws.amazon.com/xray/pricing/)) |
| AWS Ops Agent | per second of work, after the free trial | off by default ([pricing](https://aws.amazon.com/devops-agent/pricing/)) |
| Managed Grafana | per editor, per month | off by default ([pricing](https://aws.amazon.com/grafana/pricing/)) |
| Lambda, DynamoDB, API Gateway, CodeBuild | per use | small for one run |

**Cost gates:** `enable_ops_agent` and `enable_managed_grafana` are `false` by default.

**Tear down the same day:** `python scripts/lab.py cleanup`, then `terraform destroy`. The canary keeps asking questions, and paying for them, until you do.
