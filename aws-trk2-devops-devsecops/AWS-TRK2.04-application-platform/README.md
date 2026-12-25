# AWS-TRK2.04 · EKS vs ECS vs Lambda: Building a Secure AWS Application Platform

**Interactive report:** [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.04-application-platform/architecture/solution-report.html) · **Click-through guide:** [guide/click-through.md](guide/click-through.md) · **Status:** built, tested and torn down 2026-12-25 (us-east-1)

> [!NOTE]
> The claims API asks a model on Amazon Bedrock for one sentence. If your account's Bedrock quota is 0 (as the recording account's was), the call is throttled and the API answers with its own sentence. The model on EKS is self-hosted and doesn't need a quota.

## The case
Halcyon Mutual (a fictional insurer) has five teams running five different ways. The five team leads ask for **one platform: one place to run containers, functions and inference safely**, without forcing every team onto the same runtime.

## First, the words
- **Container image:** the app and everything it needs, in one file. A **registry** (Amazon ECR) stores images.
- **Amazon ECS:** AWS's own container service. **Fargate** runs the containers with no servers for you to look after.
- **Amazon EKS:** managed Kubernetes. More control, more parts, and servers you pay for by the hour.
- **AWS Lambda:** code that runs when something happens, and then stops.
- **ECS Express Mode:** one command from an image to a web address with HTTPS.
- **Pod:** the smallest thing Kubernetes runs. **Service account:** the name a pod runs under.
- **EKS Pod Identity:** ties a service account to an IAM role, so each pod gets its own permissions.
- **Pull-through cache:** ECR fetches a public image once and serves its own copy afterwards.

## What you build

| Team | Their work | Runs on | Why there |
|---|---|---|---|
| 1. Claims API | always on, takes customer requests | **ECS on Fargate** | steady work, no servers to patch |
| 2. Rates | an internal service that team 1 calls | **ECS + Service Connect** | found by name, closed to the internet |
| 3. Receipts | a file now and then | **Lambda** | nothing runs between files |
| 4. Data science | hosts its own model, knows Kubernetes | **EKS** (cost gate) | wants Kubernetes tools and full control |
| 5. Partner portal | small team, one web page | **ECS Express Mode** | an image in, an HTTPS address out |

All five share **one registry** (pull-through cache, immutable tags, clean-up rules) and **one rule**: every workload has its own role, or no role at all.

## Before you start
- Terraform 1.9 or later, Python 3.11 or later with `boto3`, the AWS CLI, and credentials for a **sandbox** account in `us-east-1`.
- No Docker and no `kubectl`: CodeBuild builds the images, and `lab.py` talks to Kubernetes itself.
- Your own public address, for `allowed_cidr`. The load balancer and the Kubernetes API only answer to it.
- Read [COST.md](COST.md). EKS bills by the hour, so it's off until you turn it on.

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # your own address; enable_eks = false for the first run
terraform init
terraform apply                                # 50 resources, about 3 minutes
cd ..
python scripts/lab.py images                   # build and push, then the ECS services start
```
Teams 1, 2, 3 and 5 work now. For team 4, set `enable_eks = true` and `terraform apply` again (26 resources, about 12 minutes).

## Prove it

| Check | Command | Expected |
|---|---|---|
| The registry | `registry` | the first pull creates the repository, with a rule from the template; the preview would remove 2 tags |
| Teams 1 and 2 | `claims` | a price with `"from": "rates"` |
| Team 3 | `receipts` | a total written a few seconds after the upload |
| Team 4 | `model`, then `ask` | the self-hosted model answers |
| Pod Identity | `identity` | one pod reads the model, one gets 403, one has no credentials |
| Team 5 | `express up` | an HTTPS address that answers |
| Stress test | `stress` | three refusals |

### What the test run showed (2026-12-25)
| Exhibit | Check | Result |
|---|---|---|
| A | Registry | repository created by the first pull, rule from the template; preview removes 2 of 4 tags |
| B | ECS and Service Connect | `/estimate?damage=hail` → 1850 from `rates`; an unknown damage type → 400 |
| C | Lambda | 3 lines, total 1850.50, 8.5 s after the upload |
| D | A model on EKS | 491 MB copied in 36 s, server ready after 62 s, the question answered |
| E | Pod Identity | `inference` read the file, `reports` got 403, `default` had no credentials |
| F | Express Mode | steady after 3.5 minutes, HTTPS answering |
| G | Stress test | privileged pod refused, unlabelled pod got no connection, replaced tag rejected |
| H | Bedrock from ECS | `ThrottlingException` (quota 0); the API still answered |

## Troubleshooting
| You see | Do this |
|---|---|
| ECS services stay at 0 tasks after the first apply | Run `images`: their image doesn't exist until then. |
| The portal's address doesn't resolve | Your router remembers an early "no such name". Wait, or try another network. |
| `Unauthorized` from EKS | Use the same AWS identity that ran Terraform. It's the cluster's admin. |
| The EKS console shows no pods | Set `console_admin_arn` to your console user and apply. |
| The Kubernetes API times out | Your public address changed. Update `allowed_cidr` and apply. |
| `ThrottlingException` from Bedrock | See the note at the top. |

## Clean up
```bash
python scripts/lab.py cleanup
terraform -chdir=terraform destroy
```
Run `cleanup` first. The portal and the cached repositories weren't made by Terraform, and the portal's load balancer would block the network from being deleted.
