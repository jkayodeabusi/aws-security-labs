# AWS-TRK2.05 · GenAIOps on AWS: Versioning, Evaluating and Deploying Bedrock Agents

**Interactive report:** [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.05-genaiops/architecture/solution-report.html) · **Click-through guide:** [guide/click-through.md](guide/click-through.md) · **Status:** built, tested and torn down 2026-12-25 (us-east-1)

> [!NOTE]
> Our test account had an Amazon Bedrock model quota of **0** (that can happen on a new account). So the agent used a small open model on our own SageMaker endpoint. With Bedrock quota, leave `enable_sagemaker_endpoint = false` and the agent uses `amazon.nova-lite-v1:0`. Everything else is the same. The Bedrock path was deployed but **not seen answering** here.

## The case
Halcyon Mutual (a fictional insurer) has an AI agent that reads each new claim and picks a route: pay fast, send an adjuster, or look for fraud. Somebody made its prompt friendlier. For three days, suspicious claims were paid on the fast track, and no alarm went off, because nothing was broken. The claims triage lead asks: **what changed, who let it out, and what stops it next time?**

## First, the words
- **GenAIOps:** treating prompts, models and agents like software: versions, tests, releases, rollback.
- **Prompt version:** a frozen copy of a prompt. Version 1 never changes. You publish version 2 instead.
- **Golden claims:** 24 claims where people already agreed on the right answer. The test set.
- **Release gate:** a step that can stop a release. A dashboard only tells you about it afterwards.
- **Model registry:** the list of your models, with each one's score and who approved it.
- **Agent endpoint:** the name that customers' requests go to. A release points it at a new agent version.
- **Drift:** the mix of answers has moved, compared with before.

## What you build

| The question | What answers it |
|---|---|
| Which words did production use on Monday? | Bedrock Prompt Management: numbered prompt versions |
| Which model, and who said yes? | SageMaker Model Registry: score and approval on every model |
| Who may let a worse prompt out? | nobody: a gate in CodePipeline scores 24 golden claims |
| What do customers talk to? | an endpoint on Amazon Bedrock AgentCore Runtime, moved only by the pipeline |
| What does the agent remember? Who does its sums? | AgentCore Memory and Code Interpreter |
| Where do suspicious claims go? | a Bedrock Flow with a separate door |
| Did the answers move? Is everybody treated the same? | two small, tested measures in `app/eval/measures.py` |

**Why our own measures?** Amazon SageMaker Clarify and Model Monitor are closed to new customers ([availability change](https://docs.aws.amazon.com/sagemaker/latest/dg/clarify-availability-change.html)). If you already use them, they still work. The formulas in `measures.py` are the published ones.

## Before you start
- Terraform 1.9 or later, Python 3.11 or later with `boto3` and `pip`, the AWS CLI, and credentials for a **sandbox** account in `us-east-1`. No Docker needed.
- Read [COST.md](COST.md). The SageMaker endpoint bills by the hour and is off by default.

## Deploy
```bash
python scripts/package.py                      # zips the agent
cd terraform
cp terraform.tfvars.example terraform.tfvars   # true = your own model on SageMaker, false = Amazon Bedrock
terraform init
terraform apply                                # 34 resources, about 9 minutes
cd ..
python scripts/lab.py prompt publish 1
```

Only with `enable_sagemaker_endpoint = true`:
```bash
python scripts/lab.py model build qwen2.5-0.5b # version 1
python scripts/lab.py model build qwen3-1.7b   # version 2
python scripts/lab.py model approve 2
python scripts/lab.py model host 2             # bills by the hour from here
```

## Prove it

| Check | Command | Expected |
|---|---|---|
| An unapproved model | `model host 1` | refused |
| The good prompt | `release 1` | the gate passes, production moves to a new agent version |
| Three claims | `ask`, then `recall` | three different routes; a new session remembers the last one |
| The friendly prompt | `prompt publish 2`, `release 2` | the gate fails, the deploy never starts |
| Friendly, with the rules kept | `prompt publish 3`, `release 3` | read the score: this one is close |
| Did the mix move? | `drift` | prompt 2 yes |
| Plain words, same treatment? | `fair` | one claim at a time, not only averages |
| Go back | `rollback <version>` | production moves, nothing is rebuilt |
| The Flow | `flow` | the suspicious claim leaves by its own door |

### What the test run showed (2026-12-25)
| Exhibit | Check | Result |
|---|---|---|
| A | Two models, one test | 0.5B model: 8 of 24, gate FAILED. 1.7B model: 24 of 24, gate PASSED |
| B | Hosting the unapproved one | **REFUSED**, "only an approved model may be hosted" |
| C | Release prompt 1 | 24 of 24, 0 suspicious on the fast track; production moved from version 2 to 3 |
| D | Three claims | hail: FAST_TRACK · receipt dated after the theft: FRAUD_REVIEW · receipts adding up to $2,450.75: ADJUSTER |
| E | Release prompt 2 | **9 of 24 (38%), 7 suspicious claims on the fast track. Stopped after 122 s, never deployed** |
| F | Release prompt 3 | 21 of 24 (88%), above the 80% line, but 1 suspicious claim on the fast track. **Stopped** |
| G | Drift against prompt 1 | prompt 2 moved the mix by 62%. Prompt 3 only by 12%, under the 20% limit: a drift alarm would have missed it |
| H | The same claims in simple English | 23 of 24 the same. One suspicious claim lost its fraud review, and all three averages still said +0.00 |
| I | Rollback | 217 s, nothing rebuilt |

> [!NOTE]
> Small models don't give exactly the same score every time. An earlier run of prompt 3 scored 22 of 24 with no suspicious claim on the fast track. Run a close one more than once.

## Troubleshooting
| You see | Do this |
|---|---|
| `ThrottlingException` from Bedrock | Your account's model quota is 0 or used up. Ask for more in Service Quotas, or use `enable_sagemaker_endpoint = true`. |
| `no file exists at .build/agent.zip` | Run `python scripts/package.py` first. |
| The pipeline shows one failed run on day one | CodePipeline starts once when it's created, before a prompt is published. Ignore it. |
| A release takes about 11 minutes | Normal. The gate takes 2 to 3 minutes. The rest is AgentCore making a new version, then moving the endpoint. |
| `REFUSED: version 1 …` | That's the lab working. Approve a version first. |
| Two different scores for the same prompt | See the note above. |

## Clean up
```bash
python scripts/lab.py cleanup
terraform -chdir=terraform destroy
```
Run `cleanup` first. It deletes the SageMaker endpoint, which Terraform doesn't know about and which **bills by the hour**.
