# AWS-TRK2.08 · Self-Healing AWS Operations with Systems Manager and EventBridge

**Interactive report:** [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.08-self-healing-ops/architecture/solution-report.html) · **Click-through guide:** [guide/click-through.md](guide/click-through.md) · **Status:** built, tested and torn down 2026-12-25 (us-east-1)

> [!NOTE]
> AWS Ops Agent (formerly DevOps Agent) is billed per second of work after its free trial. It's off by default (`enable_ops_agent = false`), and everything except the `agent` command works without it.

## The case
Halcyon Mutual (a fictional insurer) wakes its on-call engineer up to **300 times a night**. Most alerts are noise, and most fixes are the same every time. The SRE lead asks for one thing: **fix the known problems without a person, ask a person before the risky ones, and don't lose the evidence.**

## First, the words
- **Runbook:** the written steps for fixing a problem. In AWS Systems Manager it's an **Automation document** that AWS can run for you.
- **Event:** a message that says something happened. **Amazon EventBridge** receives events and starts things.
- **Pipe:** a queue on one side, a filter in the middle, a target on the other.
- **Drift:** the real setting no longer matches the one you agreed on. **AWS Config** checks for it.
- **OpsItem:** one problem that a person should look at, kept in Systems Manager **OpsCenter**.
- **Patch baseline:** the rule that says which updates a server must have.
- **Managed node:** a server that Systems Manager can reach through its agent, with no open port.

## What you build

| Tonight's problem | What handles it | Does a person decide? |
|---|---|---|
| Someone opens port 22 to the world | EventBridge starts the `close-door` runbook; AWS Config is the second pair of eyes | no |
| 300 alerts | SQS → EventBridge Pipes (filter) → one OpsItem for each cause | a person reads 2 items |
| A setting has a wrong letter in it | alarm → Ops Agent finds the cause → `restore-setting` runbook | **yes**, one approval |
| Servers miss security fixes | Patch Manager, one server at a time | no |
| A third database server that isn't paid for | License Manager refuses to start it | no |
| AWS itself has a problem | AWS Health → EventBridge → the same SNS topic | a person is told |

## Before you start
- Terraform 1.9 or later, Python 3.11 or later with `boto3`, the AWS CLI, and credentials for a **sandbox** account in `us-east-1`.
- **A CloudTrail trail that records management events.** EventBridge only sees API calls when a trail is logging.
- **No AWS Config recorder yet** in that Region. An account can have one per Region, and this lab makes it.
- Read [COST.md](COST.md).

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # enable_ops_agent = true if you want the agent
terraform init
terraform apply                                # about 70 resources, 3 minutes
cd ..
python scripts/lab.py servers                  # wait until both servers say Online
```

## Prove it

| Check | Command | Expected |
|---|---|---|
| The door, fast way | `door` | port 22 closed again after some seconds; 443 stays open |
| The door, slow way | `door 22 --config` | the same, after some minutes, found by AWS Config |
| Who did it | `who` | the OpsItem names the user |
| 300 alerts | `storm` | 2 OpsItems |
| A wrong letter | `break` | the lookup fails and the alarm goes off |
| The cause | `agent` | the agent names the overwritten setting (needs `enable_ops_agent`) |
| The repair | `restore`, then `approve` | nothing changes until you approve |
| Patches | `patch scan`, then `patch install` | missing fixes go to 0 |
| The licence | `third` | the third server is refused |
| News from AWS | `health` | EC2 events reach us, SageMaker ones don't |

### What the test run showed (2026-12-25)
| Exhibit | Check | Result |
|---|---|---|
| A | The door, EventBridge | closed after **7 seconds**; port 443 untouched |
| B | The door, AWS Config only | closed after **2 minutes 51 seconds** |
| C | Who opened it | the OpsItem names the IAM user; the Config run says "found by AWS Config" |
| D | 300 alerts in a second | 150 serious, 150 noise → **2 OpsItems** |
| E | The wrong letter | alarm after 88 s; the agent named the overwrite, the user and the time after 387 s |
| F | The approval | nothing changed while it waited; after the yes, repaired and checked in 43 s |
| G | Two servers, no way in | 0 inbound rules, 0 SSH keys; 25 missing security fixes → 0 in 560 s, one server at a time |
| H | A third database server | refused: licence limit exceeded |

## Troubleshooting
| You see | Do this |
|---|---|
| Port 22 stays open after `door` | No CloudTrail trail is recording management events. AWS Config still closes it some minutes later. |
| `MaxNumberOfConfigurationRecordersExceededException` | The Region already has a Config recorder. Use another sandbox account, or remove the recorder resources and use yours. |
| The AWS Config repair doesn't start | The runbook's role parameter must be called exactly `AutomationAssumeRole`. |
| `servers` says not Online | The agent needs a few minutes after the start. |
| The patch scan finds nothing missing | Amazon Linux 2023 only sees its own release by default. See `user_data` in `main.tf`. |
| "Failed to launch Operator access" in the Ops Agent console | Run `agent` once. It switches the web app on with the role Terraform made. |
| Terraform wants to update two or three resources on every apply | Harmless: AWS returns the same tags and remediation parameters in a different form. |

## Clean up
```bash
python scripts/lab.py cleanup
terraform -chdir=terraform destroy
```
Run `cleanup` first. The OpsItems and the agent's connection weren't made by Terraform.
