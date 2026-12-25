# AWS-TRK2.03 · Canary Deployments on AWS for EC2, Containers and Lambda

**Interactive report:** [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.03-canary-deployments/architecture/solution-report.html) · **Click-through guide:** [guide/click-through.md](guide/click-through.md) · **Status:** built, tested and torn down 2026-12-25 (us-east-1)

> [!NOTE]
> `summary` and `advise` call Amazon Bedrock. If your account's Bedrock quota is 0 (as the recording account's was), the model step returns a throttling error. The estimate, the alarm and the rollback don't depend on it.

## The case
Halcyon Mutual (a fictional insurer) has one repair-estimate service running four ways: on servers, in containers, on Elastic Beanstalk and in Lambda. The new claims model and a fix ship on the same day. The Release Manager wants one thing: **a bad release must never reach every customer, whatever it runs on, and no one should have to be watching.**

The faulty release (2.0.0) is a realistic one. It starts, and its health check passes. Then it fails every **hail** claim. A health check alone doesn't catch that. Real customer errors do.

## First, the words
- **Canary:** the new version gets a small share of real traffic first. If it misbehaves, only that share saw it.
- **Linear:** the share grows in equal steps. **All at once:** everyone gets it immediately.
- **Bake time:** how long both versions stay up while the alarm is watched.
- **CloudWatch alarm:** watches one number (here: failed requests in a minute) and changes state to `ALARM`. In this lab the alarm is the judge.
- **Lambda alias:** a name (`live`) that points at a version, and can split its traffic between two.
- **Golden image:** a server image with the updates and the app already installed and tested, so every new server is identical.
- **Instance refresh:** Auto Scaling replacing its servers in batches. A **checkpoint** is a planned pause after a batch.
- **Feature flag variants (AppConfig):** one flag with several values, and a rule that decides who gets which.

## What you build

| Runs on | Who moves the traffic | Canary | What stops it |
|---|---|---|---|
| Lambda | **AWS CodeDeploy**, on the `live` alias | 10% for 3 minutes | CloudWatch alarm on the alias's errors |
| Containers (ECS on Fargate) | **Amazon ECS** itself (`CANARY` strategy, two target groups) | 10% for 3 minutes | CloudWatch alarm on target 5xx, plus the circuit breaker for tasks that can't start |
| Servers (EC2) | **Auto Scaling instance refresh**, from a golden image made by **EC2 Image Builder** | 1 of 4 servers, then a 3-minute checkpoint | CloudWatch alarm on target 5xx |
| Elastic Beanstalk | **Beanstalk** traffic splitting | 10% for 5 minutes | Beanstalk's own health checks (no alarm setting) |
| The prompt and the model | **AWS AppConfig** feature-flag variants | 5% of claims | the same alarm as Lambda |

## Before you start
- Terraform 1.9 or later, Python 3.11 or later with `boto3`, and AWS credentials for a **sandbox** account in `us-east-1`.
- No Docker needed: the container runs a public Python image with the app passed in.
- Your own public address, for `allowed_cidr`. The load balancers only answer to it.
- Read [COST.md](COST.md). This lab runs servers and load balancers, so tear it down the same day.

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # put your own address in allowed_cidr
terraform init
terraform apply                                # 78 resources, about 6 minutes
cd ..
python scripts/lab.py status                   # everything on 1.0.0, alarms OK
python scripts/lab.py golden                   # the golden image, about 11-15 minutes; start it now
```

## Prove it
`release` sends steady customer traffic and prints one line every 20–30 seconds: who answered, how many failed, the alarm, and what the deployment is doing. Release **2.0.0** is the bad one, **2.0.1** the fix.

| Check | Command | Expected |
|---|---|---|
| Lambda, bad then good | `release function bad` · `release function good` | 10% on the new version, alarm, CodeDeploy stops and rolls back · then a clean run to 100% |
| Containers | `release containers bad` · `good` | ECS shifts 10%, alarm, `ROLLBACK_SUCCESSFUL` · then `SUCCESSFUL` |
| Servers (needs `golden` first) | `release servers bad` · `good` | one new server, checkpoint, alarm, `RollbackSuccessful` · then `Successful` |
| Beanstalk | `release beanstalk bad` · `good` | 10% on new servers, health Degraded, deployment fails, back on 1.0.0 · then 2.0.1 |
| A new prompt for 5% of claims | `prompt good`, then `split` | about 5% on v2; the same claim always gets the same prompt |
| A broken prompt (run after the Lambda releases) | `prompt bad`, then `split` | the same alarm fires, AppConfig `ROLLED_BACK`, the split is back to before |
| The AI teammate | `advise function` | code's verdict from the alarm history, plus a model's two sentences |
| Everything that happened | `history` | each deployment and why it stopped |

Don't run two releases of the same runtime at once, and run `prompt bad` when no Lambda release is under way: they share an alarm.

### What the test run showed (2026-12-25)
| Exhibit | Check | Result |
|---|---|---|
| A | Lambda, bad | alarm about 2 minutes in; CodeDeploy `Stopped`, rollback `Succeeded`. Whole run: 94% of requests on version 1, 5% on version 2, 6 failed |
| B | Lambda, good | 10% for 3 minutes, no failures, then 100% |
| C | Containers, bad | alarm at 3:08 on the watch, ECS `ROLLBACK_SUCCESSFUL`, "rolled back because of one or more active alarms" |
| D | Containers, good | 10%, then 100%, `SUCCESSFUL` in about 7 minutes |
| E | Servers, bad | one of four servers on 2.0.0; alarm at 3:35, `RollbackInProgress`; the last faulty answer at 7:43, `RollbackSuccessful` by 9:15. 708 of 4,679 requests reached 2.0.0, 243 failed |
| F | Servers, good | 25% for 3 minutes, no failures, then one server at a time; 100% on 2.0.1 at 9:46 |
| G | Beanstalk, bad | 10% on the new server, health moving between Ok, Warning and Degraded; `Failed to deploy application` **12 minutes** after the traffic shift (evaluation time: 5), back on 1.0.0 |
| H | Beanstalk, good | passed its evaluation, then 100% on 2.0.1. While it switched, 65 of 241 requests in one reading failed at the load balancer (one server, no spare) |
| I | New prompt | 947 of 1,000 claims on v1, 53 on v2 (5.3%); one claim asked 20 times always got the same prompt |
| J | Broken prompt | failures start, alarm, AppConfig `ROLLED_BACK` (reason: CloudWatch alarm); the split afterwards: 947 and 53 again |
| K | AI teammate | code verdict "roll back: the alarm fired during the release"; the model call returned `ThrottlingException` (account quota 0) |

**Two things the run taught us.** Load balancer metrics arrive a minute or two late, so a 3-minute container canary only just caught the bad release: use a longer one in production. And Beanstalk's evaluation time is a minimum, not a deadline.

## Troubleshooting
| Symptom | Cause | Fix |
|---|---|---|
| First `apply` fails on the Auto Scaling group: "Access denied… AWSServiceRoleForAutoScaling" | the account has never used Auto Scaling, and its service-linked role was created seconds ago | run `terraform apply` again |
| `golden` stays in TESTING for an hour | a test step left a process running that still held the output | fixed in this lab (`nohup`, output redirected, process stopped); do the same in your own components |
| `release` prints "waiting for … to go back to OK" | the alarm is still recovering from the last bad release; it took 9 minutes in our run | wait: a release that starts during an alarm is stopped at once |
| `InsufficientInstanceCapacity` or a vCPU limit error | the refresh and Beanstalk both add servers during a release | run one server-based release at a time, or raise the EC2 quota |
| Terraform wants to update the function or the launch template after a release | someone edited `app/estimate.py` | expected: releases are made by `lab.py`, and Terraform ignores the versions it moves |
| `destroy` stops with "actively being used in your Application and cannot be deleted" | AppConfig protects a configuration that was read in the last 60 minutes | run `python scripts/lab.py cleanup` first: it deletes the lab's own AppConfig environment and profile |
| Every URL times out | your public address changed | update `allowed_cidr` and apply |
| `summary` or `advise` prints `ThrottlingException` | Bedrock quota is 0 | expected on a new account; ask for a quota increase |

## Clean up
```bash
python scripts/lab.py cleanup                # golden image and snapshot, prompt configuration, task definitions
terraform -chdir=terraform destroy
```
Then check **EC2 → AMIs** and **Snapshots** (owned by me), and **EC2 → Load Balancers**: nothing named `halcyon-trk203` should be left.
