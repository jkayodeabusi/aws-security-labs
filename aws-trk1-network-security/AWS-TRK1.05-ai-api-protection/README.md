# AWS-TRK1.05 · Protecting an AWS AI API from Bot Abuse and Data Exfiltration: WAF, Bot Control, Network Firewall and DNS Firewall

**Interactive solution report:** [open it in your browser](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.05-ai-api-protection/architecture/solution-report.html) (architecture diagram, build phases and the real test results).

> [!NOTE]
> **What the recorded test run didn't show.** The model-written campaign report: the test account's Bedrock quota was 0. The campaign table from code is real, and the notebook's Bedrock call (throttled) proves the path through the firewall. With Bedrock quota in your account, the same scripts produce them: check **Service Quotas → Amazon Bedrock → tokens per day** before you deploy.

**Episode:** Protecting an AWS AI API from Bot Abuse and Data Exfiltration
**Track 1 · Networking and Security · Block A** · _ObttivityAI is a fictional company._

ObttivityAI sells a hosted inference API to developers. Last month's model bill tripled and nobody can say who spent it. The CFO has two questions: who is spending our tokens, and can anything in our research notebooks leave the building? This lab closes both doors and produces the evidence.

> ⚠️ Billable. Read [COST.md](COST.md) first (≈ $0.60/hour with both doors), and run `scripts/teardown.sh` the same day. **Shield Advanced is never enabled.**

## Services
| The question | Service | What it does here |
|---|---|---|
| Where do requests come in? | **Amazon CloudFront** | The only way in. Adds a secret origin header on the way to the API |
| Who gets through? | **AWS WAF** (edge web ACL) | Rate limit per IP and per API key, known bad inputs, core rule set |
| Is it a person, an SDK or a bot? | **AWS WAF Bot Control** (Common) | Labels and blocks known bots. HTTP-library signals are counted, not blocked, because customers are SDKs |
| Can they skip the edge? | **AWS WAF** (regional web ACL on API Gateway) | Refuses any request without CloudFront's origin header |
| What's it costing right now? | **Amazon CloudWatch** (embedded metric format) + alarm + **Amazon SNS** + AWS Lambda | Every call publishes its estimated cost; the alarm trips a breaker that throttles the API to a floor |
| Who are the bots? | WAF logs → **Amazon Data Firehose** → S3 → code + **Amazon Bedrock** | Code groups the log records into campaigns; the model writes the report; a human approves any block |
| Where can a notebook go? | **AWS Transit Gateway** + inspection VPC + **AWS Network Firewall** | All notebook egress is inspected centrally. Allow-list by TLS SNI and HTTP Host; everything else is dropped |
| Which names can it look up? | **Route 53 Resolver DNS Firewall** + query logs | Only approved names resolve; the rest get NXDOMAIN |
| Is there a way around the firewall? | **VPC Network Access Analyzer** | Proves no path from the notebook to an internet gateway skips the firewall, and finds the one you add |
| One policy for every AI API | **AWS Network Security Manager** (`scripts/nsm.py`) | An AI-drafted rule and a central WAF policy with remediation off. AWS Firewall Manager is shown in the console guide |
| A vendor's appliance instead? | **Gateway Load Balancer** (option) | GENEVE to a stand-in appliance that logs what it sees |

Reused: Amazon API Gateway, AWS Lambda, Amazon S3, Amazon EC2, NAT gateway, Systems Manager, IAM.

## What you build
| Piece | Range | Notes |
|---|---|---|
| Door 1 | — | CloudFront → edge web ACL → API Gateway (`/inference`, API keys, usage plan 50 rps) → inference Lambda. Regional web ACL on the stage. WAF logs to S3 through Firehose. Spend alarm → SNS → breaker |
| A paying customer | — | `obttivityai-trk105-customer-probe`, a Lambda that calls the API every 2 s from AWS with `customer-acme`'s key |
| Research VPC | 10.61.0.0/16 | **No internet gateway.** One notebook host (Amazon Linux 2023, SSM only). Default route → transit gateway |
| Inspection VPC | 10.60.0.0/16 | TGW subnet → Network Firewall endpoint → NAT → internet gateway, one AZ. Appliance mode on the attachment |
| Transit gateway | — | Two route tables: `spokes` (default → inspection) and `inspection` (10.61/16 → research) |

## Before you start
- An AWS account you can bill, Terraform ≥ 1.6, AWS CLI v2, Python 3 with `boto3`.
- Lambda concurrency: new accounts can have a limit of 10. The breaker throttles the API's usage plan rather than reserving Lambda concurrency, so it works there too.
- Bedrock model access for `us.amazon.nova-lite-v1:0` (optional). Without it, the inference function answers with a clearly labelled stand-in and still publishes a realistic cost estimate.

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # both doors on, GWLB option off
terraform init
terraform apply
```
CloudFront and Network Firewall take 5–10 minutes each.

## Prove it
```bash
scripts/verify.sh            # door1, campaigns, door2, naa (and gwlb if on)
python scripts/nsm.py run    # exhibit J (billable per hour: delete it the same hour)
```

Tested on 2026-12-14 (us-east-1, every option on):

| Exhibit | What the lab showed | Evidence file |
|---|---|---|
| **A** Bots stopped at the edge | 11,153 of 11,218 bot requests blocked in a 90-second run. The stolen-key flood got 65 answers before the per-IP rate limit caught up (WAF rate rules count in near real time, not per request), then 5,010 blocks. Every scraper and injection probe request was blocked (Bot Control, known bad inputs) | `A-bot-run.json`, `A-blocks-by-rule.json` |
| **B** The paying customer during the flood | 33 of 33 calls answered, from an AWS IP | `B-customer-during-flood.json` |
| **C** The side door | Through CloudFront: 200. Straight to the execute-api URL with the same key: 403 | `C-side-door.json` |
| **D** The spend breaker | A leaked key at 1 call a second with long prompts and an SDK user agent: 50 of 50 got through the edge (it looks like a customer). The spend alarm went to ALARM, the breaker cut the API to 1 request a second (burst 2), and the paying customer still got 3 of 3 answers at the floor | `D-breaker.json` |
| **E** Campaigns from the WAF logs | 24,067 records → 10 candidate campaigns, by code (action, rule, client IP masked, user agent), each with request IDs. The model's write-up wasn't captured (Bedrock quota) | `E-campaigns.json` |
| **F** Approved egress | The notebook reached Bedrock through the firewall (Bedrock itself answered: the account's daily token quota) | `F-G-H-notebook.txt` |
| **G** Unapproved egress | Upload to an unapproved host and a TLS connection to a raw IP both dropped (curl timed out); 20 alert lines in the firewall log | `F-G-H-notebook.txt`, `G-firewall-alerts.json` |
| **H** DNS | The exfil domain got NXDOMAIN from DNS Firewall; the query log shows the BLOCK | `H-dns-firewall-log.json` |
| **I** No way around | Network Access Analyzer: no path from the notebook to an internet gateway that skips the firewall. With `break_bypass=true`: 2 findings | `I-naa-no-bypass.json`, `I-naa-bypass.json` |
| **J** One policy, centrally | Network Security Manager: an AI draft from one English sentence (it referenced a placeholder rule group ARN, so it needs a human), then a rule (AWS known bad inputs) → template → policy (remediation off) → scope (CloudFront distributions tagged for this lab) → deployment ACTIVE; coverage IN_EFFECT on the distribution; the distribution's own web ACL unchanged. Deleted ~10 minutes later | `J-*.json` |
| **K** GWLB option | The stand-in appliance logged the notebook's flow to 198.51.100.10 inside GENEVE | `K-appliance-geneve.txt` |

**What testing taught (and the lab now does):**
- **HOME_NET.** Network Firewall's domain lists inspect only traffic from `HOME_NET`, which defaults to the firewall's own VPC. In a central-inspection design, the spokes are elsewhere, so nothing matched the allow-list and the default drop caught everything, Systems Manager included. The rule group now sets HOME_NET to both VPCs.
- **Log delivery.** The firewall logged nothing until a CloudWatch Logs resource policy for `delivery.logs.amazonaws.com` existed. The lab creates it.
- **The breaker's threshold** has to sit between normal traffic and abuse. Set too low, the paying customer's own traffic trips it.
- **Fail fast.** With retries on, a throttled model held customers' requests for 10 seconds or more. The function now makes one attempt and falls back.

## Stress test: the shortcut
```bash
terraform -chdir=terraform apply -var break_bypass=true    # someone "just" adds an internet gateway to the research VPC
python scripts/lab.py naa                                   # Network Access Analyzer finds the path around the firewall
terraform -chdir=terraform apply -var break_bypass=false
```

## Click-through
[console-guide.md](console-guide.md) builds the same thing in the console, including Firewall Manager (look, don't buy).

## Clean up
```bash
scripts/teardown.sh   # NSM resources, terraform destroy, sweep for anything tagged Episode=AWS-TRK1.05, Shield check
```

## Architecture pack
- [architecture/solution-report.html](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.05-ai-api-protection/architecture/solution-report.html): the interactive diagram and report
- [architecture/adr-001-edge-first-and-central-egress.md](architecture/adr-001-edge-first-and-central-egress.md)
- [architecture/threat-notes.md](architecture/threat-notes.md)
- [architecture/diagram.md](architecture/diagram.md)

## Troubleshooting
| Symptom | Cause | Fix |
|---|---|---|
| Your own calls get 403 at the edge | You hit the per-IP rate limit while testing | Wait 5 minutes, or raise `rate_limit_per_ip` |
| The breaker never trips | Spend under the threshold | Lower `spend_alarm_usd_per_5min`; the alarm needs a minute or two of data |
| API is slow after the test | The breaker throttled it | Reset the usage plan (see [app/breaker.py](app/breaker.py)), or `terraform apply` (the throttle is ignored by Terraform after it trips: use the CLI) |
| Notebook never shows up in Systems Manager; no allowed traffic at all | The rule group's `HOME_NET` doesn't include the spoke VPC. Domain lists only inspect traffic from HOME_NET, which defaults to the firewall's own VPC | Set HOME_NET to the inspection and spoke CIDRs (done in [door2.tf](terraform/door2.tf)); reboot the host so the SSM agent retries |
| Notebook commands time out | SSM endpoints not in the allow-list, or the firewall still provisioning | Check `approved_domains`; wait for the firewall to be READY |
| `nsm.py run` fails with ValidationException | NSM not available or the API changed | It's a new service: check the console; nothing else depends on it |
