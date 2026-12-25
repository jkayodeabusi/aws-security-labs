# AWS-TRK2.09 · Testing AWS Disaster Recovery and RTO/RPO with Fault Injection Service

**Interactive report:** [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.09-disaster-recovery/architecture/solution-report.html) · **Click-through guide:** [guide/click-through.md](guide/click-through.md) · **Game-day plan:** [docs/gameday-plan.md](docs/gameday-plan.md) · **Status:** built, tested and torn down 2026-12-25 (us-east-1 and us-west-2)

> [!WARNING]
> This lab breaks things on purpose. Run it in a **sandbox account** only. Every experiment is limited to the lab's own resources, and `python scripts/lab.py stop` ends all of them.

## The case
Halcyon Mutual (a fictional insurer) has a disaster recovery plan, and nobody knows if it works. The regulator has two numbers with a signature under them: customers are back within **15 minutes**, and at most **1 minute** of work is lost. The regulator wants to see it, not to read about it.

So we break a zone. Then a whole Region. Then the thing nobody was watching.

## First, the words
- **RTO**, recovery time objective: how long customers may wait until the service is back.
- **RPO**, recovery point objective: how much work may be lost, counted in time.
- **Zone:** one or more data centres. A **Region** has several of them.
- **Warm standby:** a small copy of the service that's always on in another Region, and grows when you need it.
- **Game day:** a day when you break things on purpose, with a plan and a red button.
- **Failback:** going home again.

## What you build

| Piece | Job | Where |
|---|---|---|
| Claims service, twice | 3 servers at home, 1 awake in the standby Region | [region/](terraform/region) |
| DynamoDB global table | copies every claim to the other Region | [main.tf](terraform/main.tf) |
| ARC zonal shift | leaves one zone, for a while | [recover.tf](terraform/recover.tf) |
| ARC Region switch | the recovery plan: grow the servers, then move the customers. There and back | [recover.tf](terraform/recover.tf) |
| Fault Injection Service | three experiments: zone, Region, copy. And a red button | [break.tf](terraform/break.tf) |
| Resilience Hub | compares the design with what's signed | [recover.tf](terraform/recover.tf) |
| Bedrock fallback | other Region, smaller model, then a saved sentence | [server.py](app/server.py) |
| Gate: `enable_aurora_global` | a relational database in both Regions | [aurora.tf](terraform/aurora.tf) |
| Gate: `enable_drs` | one old server that nobody can rebuild, copied disk by disk | [drs.tf](terraform/drs.tf) |

## Before you start
- Terraform 1.9 or later, Python 3.11 or later with `boto3`, the AWS CLI, and credentials for a **sandbox** account.
- Your own public address for `allowed_cidr`. Nobody else can reach the lab.
- No domain needed: `claims.halcyon.test` is made up, and only the lab's own name servers know it.
- No Bedrock quota needed. If your account may not run models, you see the fallback work.
- Read [COST.md](COST.md).

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # put your own address in
terraform init
terraform apply                                # about 6 minutes
terraform apply -var enable_aurora_global=true -var enable_drs=true   # optional, about 20 minutes more
cd ..
python scripts/lab.py ready
```

## Prove it

| Check | Command | Expected |
|---|---|---|
| Both Regions answer | `ready` | customers go to us-east-1 |
| Would the plan work? | `plan` | `passed` from both Regions |
| What does the design promise? | `score` | a policy, met or breached, and why |
| Lose a zone | `gameday zone` | a third of the claims fail until you shift |
| Lose the Region | `gameday region` | RTO and RPO, measured |
| Go home | `back` | wait 20 minutes for the experiment to end |
| Stress test | `gameday copy` | everything looks fine, and it isn't |
| The models say no | `ask` | HTTP 200 and a useful sentence |
| The gates | `aurora`, `drs agent`, `drs status`, `drs drill` | |

### What the test run showed (2026-12-25)
| Exhibit | Check | Result |
|---|---|---|
| A | Resilience Hub, before any test | 38 of 100. "Region" is breached on paper |
| B | One zone can't reach the database | 28% to 40% of the claims fail while the load balancer says **3 of 3 healthy** |
| B | After the zonal shift | the last failure came **20 seconds** later |
| C | Every server in us-east-1 is gone | **RTO 71 seconds** (signed: 15 minutes) |
| D | Claims we said yes to | **0 of 103** lost (signed: 1 minute) |
| E | Going home | 0 of 925 claims failed |
| F | **The copy stops** | 0% failures, and **344 of 360 claims unprotected**. That's 88 seconds, and the metric had no number at all: **RPO missed** |
| G | Aurora: planned move there and back | writes after 47 and 46 seconds, nothing lost |
| H | The old server, copied by DRS: first copy, then a drill | 8 GiB copied in about 12 minutes, and a drill started its twin in us-west-2 after **7.6 minutes**. The original kept running |
| I | Three models refuse | the customer still gets an answer |

**Read C with care.** The script pressed the button the moment everything failed. A person needs longer. The other 14 minutes are for them.

### The decision: how ready is ready enough?
| | A month, this lab's sizes | When the Region dies |
|---|---|---|
| Pilot light: only the data is there | $135.67 | start every server first, if there are any to get |
| **Warm standby: one server is awake** | **$142.44** | somebody answers at once, and the rest follows |
| Active-active: both work all day | $155.98 | nothing to start, but two places write the same data |

With tiny servers the difference is small. With a real fleet it's most of the bill. Warm standby met the target with 14 minutes to spare, so that's what we defend.

## Troubleshooting
| You see | Do this |
|---|---|
| `inconsistent result after apply` for the plan | AWS returns the two workflows sorted by Region. Keep the `sort()` in `recover.tf`. |
| The plan's check says `actionRequired` | Read the reasons with `lab.py plan`. The check runs from time to time, so a fix shows up later. |
| `drs agent` fails with `No space left on device` | `/tmp` on Amazon Linux 2023 is in memory. The lab installs from `/var/tmp`. |
| `back` says it's waiting | The Region experiment blocks new servers for 20 minutes. Wait, or run `stop`. |
| `destroy` can't delete a subnet in us-west-2 | A DRS replication server is still there. Run `cleanup` first. |
| `destroy` says `Cannot delete Replication Configuration Template` | Old DRS job records are left, and the old server is still running. List them with `aws drs describe-jobs --region us-west-2`, delete each with `aws drs delete-job --region us-west-2 --job-id <id>`, then run `destroy` again. `cleanup` does this for you when you run it before `destroy`. |
| `destroy` can't delete the VPC in us-west-2 | Elastic Disaster Recovery left a security group in it ("default Conversion Server Security Group"). `cleanup` deletes it; by hand: **VPC → Security groups**. |

## Clean up
```bash
python scripts/lab.py cleanup
terraform -chdir=terraform destroy -var enable_aurora_global=true -var enable_drs=true
```
Then look for leftovers in **both** Regions: snapshots, volumes and servers named `AWS Elastic Disaster Recovery`.
