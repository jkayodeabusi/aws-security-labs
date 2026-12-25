# AWS-TRK2.DR-D · Designing a Cost-Efficient AWS Delivery Platform for AI Apps

**Interactive report:** [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.DR-D-cost-efficient-platform/architecture/solution-report.html) · **Click-through guide:** [guide/click-through.md](guide/click-through.md) · **Decisions:** [docs/adr](docs/adr) · **Status:** built, tested and torn down 2026-12-25 (us-east-1)

> [!NOTE]
> This is a **Design Room**. The platform that costs $4,001 a month exists only as a cost model: its quantities are our assumptions, and its prices come from AWS. What Terraform really builds is the part that keeps the bill under control: tags, budgets, alerts, a golden path and office hours.

> [!NOTE]
> **Amazon Bedrock quota.** New accounts can have a daily token quota of 0, and ours did. The `team` command then ends in `ThrottlingException`. Counting tokens (`tokens`) still works, and it's free.

## The case
Halcyon Mutual (a fictional insurer) has a delivery platform that works. Then the bill comes in at almost **three times the budget**. The CFO asks: **who spent it, what will it cost after you redesign it, and how do I find out next time before the month is over?**

## First, the words
- **Budget:** a number somebody signed, and an alert when the real or expected bill passes it.
- **Forecast:** what AWS expects the whole month to cost, based on the days so far.
- **Anomaly:** spending that doesn't look like your normal days. Nobody has to set a number for it.
- **Cost allocation tag:** a label on a resource, such as `Team=claims`, that also shows up on the bill.
- **Cost category:** AWS's service names sorted into words the business uses.
- **Token:** a piece of a word. AI models charge for the tokens you send and the tokens you get back.
- **Golden path:** the easy, ready-made way to run a service. It already has the tags, the budget and the limits in it.
- **Commitment (Savings Plan):** a promise to spend a fixed amount every hour for one or three years, for a lower price.

## What you build

| The CFO's question | What answers it |
|---|---|
| Who spent it? | tags from the golden path, a cost category, one Bedrock inference profile per team |
| When do I hear about it? | AWS Budgets (80%, 100%, forecast), Cost Anomaly Detection, one SNS topic |
| What should run where? | the same job measured on Lambda and Fargate; two runtimes, not five |
| What does nobody use? | office hours for dev, short log retention, no endpoint between tests |
| Is the new number right? | the AWS Pricing Calculator, Compute Optimizer, Cost Optimization Hub |
| Should we commit for a year? | not yet: see [ADR 5](docs/adr/0005-commit-last.md) |

## Before you start
- Terraform 1.9 or later, Python 3.11 or later with `boto3`, the AWS CLI, and credentials for a **sandbox** account.
- **Cost Explorer** must have been opened once in the account.
- To see the billing pages with an IAM user, the root user has to switch on *IAM user and role access to Billing information* once. The scripts work without it.
- Read [COST.md](COST.md).

## Deploy
```bash
cd terraform
terraform init
terraform apply                                    # about 35 resources, 1 minute
# also switch on Compute Optimizer and Cost Optimization Hub for the account (no charge):
terraform apply -var enable_account_settings=true
cd ..
```
Use the same `-var` when you destroy.

## Prove it

| Check | Command | Expected |
|---|---|---|
| The real bill | `python scripts/lab.py bill` | this month, by service, against your budget |
| The redesign | `model` | as built, redesigned, and the reason on every line |
| A second opinion | `estimate` | the AWS Pricing Calculator gives the same dollars |
| One question | `tokens` | the whole policy against the chapters it needs |
| The same job | `bench` | milliseconds and dollars on Lambda and Fargate |
| Office hours | `hours` | the dev service goes to 0, then comes back |
| The golden path | `refuse` | no owner, no budget, or its own runtime: refused |
| Who asks the AI | `team claims` | the call goes through the team's own profile |
| A commitment | `discount` | what one year would save, and what AWS recommends |
| Limits | `quotas` | how close you are |
| Evidence | `optimizer`, `review`, `alerts` | findings, risks, and messages that arrived |
| Stress test | `model 10` | ten times the questions |

### What the test run showed (2026-12-25)
| Exhibit | Check | Result |
|---|---|---|
| A | The real bill of our test account | **$13.53** against a $5 budget: 2.7 times. All three budget alerts show Exceeded |
| B | Cost Anomaly Detection | six unusual days found; the largest was +1,245.83% on one service, only $2.99 |
| C | The redesign | **$4,001 → $717** a month. Budget: $1,500 |
| D | One question to the AI | **3,450 tokens → 406**, the same model |
| E | One million small jobs | Lambda $0.48 to $0.70. A busy Fargate task $0.16, but it costs $7.21 a month even when it's idle |
| F | Dev at night | 0 tasks 113 s after we set the test clock, back to 1 after 108 s. 64% fewer hours |
| G | A service without an owner | refused, and so is one without a budget |
| H | The model through the team's profile | tagged `Team=claims`; the call was throttled (quota 0) |
| I | AWS Pricing Calculator | $2,152.56 and $596.19: equal to our model to the cent (without tokens) |
| J | One-year commitments | 12% to 28% off. AWS recommends **nothing** for this account |
| K | Compute Optimizer, Well-Architected | 0 findings so far; high risks 10 → 2, by our own answers |
| L | Ten times the questions | $20,633 as built. Redesigned, $1,807: over the budget again |

**What we didn't see:** no alert message had reached the queue by the end of the run, although the console showed Exceeded. AWS refreshes billing data [up to three times a day](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-managing-costs.html), so give it a day. The cost category still said "not sorted yet" for the same reason.

## Troubleshooting
| You see | Do this |
|---|---|
| `IAM user access not activated` on Cost Explorer, Cost Categories or Bills | Only the root user can switch it on: account menu → Account → IAM user and role access to Billing information. |
| `ValidationException` when you activate a tag | AWS hasn't seen that key on the bill yet. Wait a day, then set `active_tags = ["Project", "Episode"]`. |
| `ThrottlingException` from `team` | Your Bedrock quota is 0 or used up. The tag on the profile is still correct. |
| `Model use case details have not been submitted` | Anthropic models need a short form first (Bedrock → Model catalog). The profiles use Amazon Nova Lite, which doesn't. |
| Compute Optimizer finds nothing | It needs 24 to 30 hours of metrics, and then up to a day to look at them. |
| `hours` says 0 running and stays there | You stopped it halfway. Run `hours` again: it ends with one task running. |

## Clean up
```bash
python scripts/lab.py cleanup
terraform -chdir=terraform destroy -var enable_account_settings=true
```
