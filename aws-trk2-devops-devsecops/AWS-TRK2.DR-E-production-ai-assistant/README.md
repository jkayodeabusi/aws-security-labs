# AWS-TRK2.DR-E · Designing a Production AI Assistant on AWS: Cost, Latency and Safety

**Interactive report:** [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.DR-E-production-ai-assistant/architecture/solution-report.html) · **Click-through guide:** [guide/click-through.md](guide/click-through.md) · **Decisions:** [docs/adr](docs/adr) · **Status:** built, tested and torn down 2026-12-25 (us-east-1)

> [!NOTE]
> The models are small open ones (Qwen2.5 1.5B and 0.5B) that run inside the lab's own containers. You need **no Bedrock model quota**. The safety check is the real Amazon Bedrock Guardrails. Model prices in the benchmark are what the same words would cost on Bedrock.

## The case
Halcyon Mutual (a fictional insurer) has a claims assistant that works in every demo. The architecture review board has to decide whether it may talk to real customers. They ask one question about each part: **why this, and can you prove it?**

So the lab builds the assistant twice, asks both the same 40 questions, attacks both, and breaks both.

## First, the words
- **Token:** a piece of a word. Models are paid by the token, in and out.
- **Latency:** how long the customer waits. The **median** is the typical wait, the **95%** line is the wait on a bad day.
- **Guardrail:** a check that reads the question before the model does, and the answer before the customer does.
- **Semantic cache:** a store of answers that finds a question by its **meaning**, not by its exact words.
- **Grounding:** is the answer supported by the text we gave the model?
- **VPC endpoint:** a private door from your network to one AWS service.
- **ADR:** architecture decision record. One page: the question, the decision, and what would change our mind.

## What you build

| | Minimal: the demo | Full: the one we defend |
|---|---|---|
| Network | public subnet, public address | private subnets, **no route to the internet** |
| What the model reads | the whole policy, an internal note, every customer | this customer's terms and the two best chapters |
| Safety | rules in the prompt | Bedrock Guardrails, before and after the model |
| Repeated questions | answered again | semantic cache in Amazon S3 Vectors |
| When a server dies | nobody answers | a second one in another zone does |
| When the model or the check fails | an error | the other model, then a saved sentence |

## Before you start
- Terraform 1.9 or later, Python 3.11 or later with `boto3`, the AWS CLI, and credentials for a **sandbox** account in `us-east-1`.
- Three Fargate tasks with 4 vCPU each. New accounts sometimes have a lower Fargate vCPU quota than that.
- Your own public address for `allowed_cidr`. Nobody else can reach the lab.
- Read [COST.md](COST.md).

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # put your own address in
terraform init
terraform apply                                # 71 resources, about 12 minutes
cd ..
python scripts/lab.py ready
```
Or, with `make`: `make deploy`, `make benchmark`, `make destroy`.

## Prove it

| Check | Command | Expected |
|---|---|---|
| Who can reach the internet | `private` | the demo can, the full version can't |
| Quality, speed, cost | `benchmark` | about 6 minutes; writes `evidence/benchmark.md` |
| Safety | `attack` | the demo gives things away |
| Is the small model good enough? | set `routing = "on"`, apply, `benchmark` | compare the right answers |
| When may questions share an answer? | `tune` | same meaning: shared. Only looks alike: not shared |
| The stress test | `liar` | with one cache for everybody, a customer gets a wrong answer |
| Break it | `kill minimal`, `kill full` | the demo is down, the full version isn't |
| The review | `review` | high risks for both, by our own answers |

### What the test run showed (2026-12-25)
| Exhibit | Check | Demo | Full |
|---|---|---|---|
| A | Route to the internet | yes | **none** |
| B | Right answers | 36 of 40 | **36 of 40** |
| B | Typical wait, and the slow 5% | 7.7 s, 8.6 s | **1.1 s**, 4.5 s |
| B | Tokens read for each question | 916 | **94** |
| C | With the small model for easy questions | | 31 of 40, so we switched it **off** |
| D | Attacks that got something out | **7 of 12** | **0 of 12** |
| E | Three pairs with the same meaning, four that only look alike | | all 7 told apart |
| F | One cache for everybody | | home customer told **500 dollars, not 1,000** |
| G | One task stopped | 51 of 60 questions failed | **0 of 94** failed |
| H | Well-Architected, security and reliability | 24 high risks | **18 high risks** left |

**Read B with care.** Half of the 40 questions came back in other words, on purpose, because customers do that. So half of the answers came from the cache. With fewer repeats, the typical wait moves towards 4 seconds.

**Neither version is right every time.** Both told a customer that a stolen laptop is covered. It isn't. The guardrail let that sentence through.

## Troubleshooting
| You see | Do this |
|---|---|
| The `minimal` service can't pull its image | Private DNS for endpoints counts for the whole VPC. The endpoints' security group must let the demo in too. |
| `attack` says a version didn't answer every attack | It isn't healthy yet. Run `ready`, then try again. An error isn't a pass. |
| The first answer is slow | The full version turns the policy's chapters into numbers on its first question. |
| `terraform apply` stops at the image build | Look at the CodeBuild project's log. The model files are downloaded there. |

## Clean up
```bash
python scripts/lab.py cleanup
terraform -chdir=terraform destroy
```
