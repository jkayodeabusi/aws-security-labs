# Cost · AWS-TRK2.01

US East (N. Virginia) list prices from the AWS pricing pages, checked on 2026-12-16. Check them again before you deploy.

| Line | Rate | In this lab | Per hour |
|---|---|---|---|
| EC2 t3.micro (t3.nano ran out of memory installing the CodeDeploy agent) | $0.0104 per hour (Price List API, 2026-12-16) | staging + production | ≈ $0.02 |
| Public IPv4 address | $0.005 per hour | 2 servers | $0.01 |
| AWS KMS customer managed key | $1 per month, prorated hourly; **not charged while pending deletion** | 1 | ≈ $0.0014 |
| CodePipeline V2 | $0.002 per action execution minute; 100 free minutes a month per account; manual approval isn't charged | a few runs | ≈ $0 |
| CodeBuild `general1.small` | $0.005 per build minute; 100 free minutes a month | ~1 minute a build | ≈ $0 |
| CodeDeploy to EC2 | no charge for EC2: the Price List only bills on-premises instance updates ($0.02 each) | 2 per run | $0 |
| CodeArtifact | storage and requests, with a monthly free tier | a few MB of Python packages | < $0.01 |
| Lambda, EventBridge, CloudWatch Logs, S3 | per request / GB | the explainer, logs, artifacts | < $0.01 |
| Bedrock (build explainer) | per token, Amazon Nova Lite | ~300 tokens per failed build | < $0.01 |

**Total: about $0.04 an hour.** A two-hour run costs well under $0.10.

Run `terraform destroy` the same day.
