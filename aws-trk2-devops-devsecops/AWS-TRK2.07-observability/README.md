# AWS-TRK2.07 · Troubleshooting a Slow AI App on AWS with CloudWatch and X-Ray

**Interactive report:** [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.07-observability/architecture/solution-report.html) · **Click-through guide:** [guide/click-through.md](guide/click-through.md) · **Status:** built, tested and torn down 2026-12-25 (us-east-1)

> [!NOTE]
> The model runs **inside the lab's own container** (an open model, Qwen2.5 1.5B), so you need no Amazon Bedrock quota. Everything here works the same way when the model is a Bedrock call: it's one more step in the trace.

## The case
Halcyon Mutual's claims adjusters (a fictional insurer) ask an AI assistant about policies while the customer is on the phone. They were promised an answer **within 6 seconds**. Lately it's slower, and four teams each say it isn't them. Their manager asks: **where does the time go, and how will we know before the phone rings?**

## First, the words
- **Trace:** the story of one request, from the front door to the answer. **AWS X-Ray** keeps them.
- **Span** (X-Ray says *segment* and *subsegment*): one step in that story, with a start and an end.
- **Percentile (p90, p99):** p99 = 8 seconds means that 1 answer in 100 took longer than 8. An average hides that one.
- **Objective (SLO):** the promise as a number: 95% of answers within 6 seconds.
- **Canary:** a small script that asks a real question every two minutes, day and night.
- **Sampling:** recording some requests instead of all of them.

## What you build

| Question | What answers it |
|---|---|
| Is it slow for real people? | CloudWatch RUM, in their browser |
| Is it slow when nobody is using it? | CloudWatch Synthetics canary, and an alarm |
| Are we keeping the promise? | Application Signals objective |
| Which step is slow? | X-Ray trace: retrieval, tool, model |
| Why is that step slow? | CloudWatch Logs Insights |
| Is the model itself in trouble? | Amazon Managed Service for Prometheus, fed by the model server |
| Who changed what? | AWS Ops Agent (optional) |

The app: API Gateway → load balancer → one Fargate task (the assistant and the model) → two Lambda functions over one DynamoDB table.

## Before you start
- Terraform 1.9 or later, the AWS CLI, and credentials for a **sandbox** account in `us-east-1`.
- Python 3.11 or later with `boto3`, and it must answer to the name **`python`**. Terraform calls it during `apply` to build the images in CodeBuild, so you don't need Docker.
- Read [COST.md](COST.md).

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # enable_ops_agent = true if you want the agent
terraform init
terraform apply                                # about 76 resources, 7 minutes
cd ..
python scripts/lab.py setup                    # Application Signals, once per account
```

## Prove it

| Check | Command | Expected |
|---|---|---|
| It works | `ask 6` | right answers, average under 6 s |
| Where the time goes | `where`, `trace` | almost all of it in the model |
| Break it | `fault on`, `ask 8` | the promise is broken |
| Find the step | `trace` | retrieval went from milliseconds to 3 seconds |
| Find the reason | `logs` | retrieval **waits**; the search itself is fast |
| Rule out the model | `model` | nothing is queuing |
| Nobody had to call us | `canary` | failed runs, and the alarm is on |
| The promise as a number | `objective` | the share of answers within 6 s, against 95% |
| A second opinion | `investigate` | the agent names the changed setting (needs `enable_ops_agent`) |
| What tracing costs | `cost`, `sampling 5`, `sampling 5 app` | the price of 100%, and what you lose with less |
| Put it back | `fault off` | |

### What the test run showed (2026-12-25)
| Exhibit | Check | Result |
|---|---|---|
| A | Healthy | average **3.9 s**. 43 traces: model 94% of the time, retrieval 3%, tool 3% |
| B | The fault is on | average **6.3 s**, promise broken |
| C | The slowest trace | 6,754 ms = **retrieval 3,054** + tool 25 + model 3,655 |
| D | Inside retrieval | waiting 3,025 ms, searching 5 ms |
| E | The canary | failed, alarm on 2 min 51 s after the fault |
| F | The objective | after our load tests, **74.0%** kept, with the fault still off; the promise is 95% |
| G | The agent | named the overwritten setting, the user and the time after 397 s |
| H | The agent, second run | also found that **our own load test** had overloaded the model server |
| I | Sampling | the same 5% rule: **18 of 20** kept when the gateway decides, **1 of 20** when the app decides |

## Troubleshooting
| You see | Do this |
|---|---|
| `apply` stops at `terraform_data.images` | `python` isn't on your path, or it has no `boto3`. Fix that and apply again. |
| `where` says "no traces yet" | X-Ray needs up to 30 seconds. |
| The service is missing in Application Signals | Run `setup`, ask some questions, wait up to 10 minutes. |
| Slow answers although the fault is off | Two questions at the same moment share four processors. Ask one at a time. |
| `model` says "no data yet" | The first numbers arrive after a minute or two. |
| `sampling 5` still records everything | whoever sees the request first decides, and here that is API Gateway. With our small traffic it kept nearly everything. `sampling 5 app` switches the gateway's tracing off, so the app decides |
| "Failed to launch Operator access" in the Ops Agent console | Run `investigate` once. It switches the web app on. |

## Clean up
```bash
python scripts/lab.py cleanup
terraform -chdir=terraform destroy
```
Run `cleanup` first. The objective, the agent's connection and three log groups weren't made by Terraform.
