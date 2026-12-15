# AWS-TRK1.01 · Securing an AWS Bedrock AI Workload Without Public Internet

**Interactive solution report:** [open it in your browser](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.01-bedrock-private-access/architecture/solution-report.html) (architecture diagram, build phases and the real test results).

> [!NOTE]
> **What the recorded test run didn't show.** Bedrock's answers: Knowledge Base ingestion, the cited answer and the AI teammate's explanation. The calls reached Bedrock through the private endpoints and were turned away with 429, because the test account's Bedrock quota was 0, which proves the private path. Traffic Mirroring and partner PrivateLink are options that weren't run. With Bedrock quota in your account, the same scripts produce them: check **Service Quotas → Amazon Bedrock → tokens per day** before you deploy.

**Track 1 · Networking and Security · Block A: The Network**

> **The case.** Halcyon Mutual's new claims assistant reads claim files and answers adjusters' questions. Legal has one requirement: *not one packet may touch the public internet, and the assistant must not be able to reach anything but approved AWS services.* Halcyon's current network sends everything out through a NAT gateway. This lab builds the network that proves the requirement is met, and shows you how to prove it yourself.

_Halcyon Mutual is fictional. See [world/halcyon-mutual.md](../world/halcyon-mutual.md)._

## Services
| Taught in this episode | Role in the solution |
|---|---|
| Amazon VPC: subnets, route tables, security groups, network ACLs, dual-stack IPv6 | The private network, with two tiers and no route out |
| VPC Block Public Access | An optional region-wide guard: no internet gateway can open a door later |
| VPC IP Address Manager (IPAM) | The VPC's range comes from Halcyon's address plan, not a guess |
| VPC endpoints: S3 gateway + endpoint policies | Private S3 access, limited to the claims bucket |
| AWS PrivateLink: interface endpoints, plus an endpoint service (optional) | Private Bedrock access; Halcyon publishing the assistant to a partner |
| VPC Flow Logs (custom format) | A record of where traffic actually went |
| VPC Traffic Mirroring (optional) | A packet copy for inspection; shows what TLS hides |
| VPC Reachability Analyzer | Proof: the path to Bedrock exists, the path to the internet doesn't |
| Amazon Bedrock | The model that writes answers |
| Amazon Bedrock Knowledge Bases | Retrieval over Halcyon's claim documents, with citations |
| Amazon S3 Vectors | The vector store behind the Knowledge Base |

Also used: Amazon S3, AWS Lambda, Amazon EC2 (optional), IAM, CloudWatch Logs.
**AI as the asset:** a private RAG assistant. **AI as the teammate:** `scripts/explain_flows.py` lists every destination the VPC sent traffic to. Code, not the model, sorts each one into *inside the VPC*, *S3 through the gateway endpoint* or ***outside***, and sets the verdict. Then the model explains it in plain language.

## What you build
See [architecture/diagram.md](architecture/diagram.md). In short:
- **The VPC:** a VPC from an IPAM pool with IPv4 and IPv6, and two tiers (**app** and **endpoints**) in two AZs. **No internet gateway, no NAT, no default route.**
- **The doors out:** an S3 gateway endpoint, plus `bedrock-agent-runtime` and `bedrock-runtime` interface endpoints, each with a policy that allows only Halcyon's Knowledge Base and the approved models.
- **The assistant:** a Lambda claims assistant in the app tier. A security group lets it talk to the endpoints, and to S3 through the gateway prefix list, and nothing else.
- **The brain:** claim documents in S3 → Knowledge Base → S3 Vectors index.
- **The proof:** Flow Logs, plus two Reachability Analyzer paths, one that must succeed and one that must fail.

## Before you start
- An AWS account you can experiment in (**a sandbox account is best**), and the AWS CLI v2 signed in.
- Terraform ≥ 1.9, Python 3 with `boto3` (`pip install boto3`), and bash (Linux, macOS, WSL or Git Bash).
- Bedrock model access in your region for **Titan Text Embeddings V2** and **Amazon Nova Lite**, or set `generation_model_id` to a model you have.
- Read [COST.md](COST.md). The default build costs about **$1 a day**. Set a budget alert.

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # optional: edit region, switches
terraform init
terraform apply
```

## Prove it
```bash
../scripts/verify.sh
```
| Check | Expected (default build) |
|---|---|
| Knowledge Base sync | `COMPLETE` |
| Bedrock name inside the VPC | resolves to **private** IPs |
| Internet from the app tier | **BLOCKED** |
| Claim documents through the S3 gateway endpoint | 4 listed |
| Ask the assistant | answer + `hail-claims-sop.md` cited |
| Reachability: app → Bedrock endpoint | path found |
| Reachability: app → 1.1.1.1:443 | **no path**, plus the component that blocks it |

Then ask the AI teammate where the traffic went (wait 2–3 minutes for Flow Logs to arrive):
```bash
python ../scripts/explain_flows.py --minutes 15
```
Run it again after the before/after below, with a window that covers both designs. The NAT design's traffic to the internet shows up as **OUTSIDE**, with the time it started.

## Before and after (the decision beat)
```bash
terraform apply -var legacy_open_egress=true    # Halcyon's OLD design: NAT + open egress
../scripts/verify.sh                            # internet: REACHABLE. Reachability: path found
terraform apply                                 # back to the private design
```
Why endpoints won, with the cost break-even: [architecture/adr-001-nat-vs-endpoints.md](architecture/adr-001-nat-vs-endpoints.md).

## Break it
```bash
terraform apply -var break_remove_agent_endpoint=true
../scripts/verify.sh     # the assistant has no path to the Knowledge Base, and no internet to fall back on
terraform apply          # restore
```
The lesson: there's no hidden way out. Remove the one door, and the assistant goes dark instead of quietly finding another path.

## Optional parts
| Switch | What it adds |
|---|---|
| `enable_partner_privatelink = true` | Halcyon becomes a PrivateLink **provider** (NLB → ALB → Lambda). A broker VPC with the **same CIDR** consumes the service. `verify.sh` step 7 proves overlapping CIDRs don't matter. |
| `enable_traffic_mirroring = true` | A claims worker and a sensor. Connect to the sensor with Session Manager and run `sudo tcpdump -nn -i any udp port 4789`. |
| `enable_vpc_block_public_access = true` | ⚠️ Region-wide for the account. |
| `enable_bedrock_invocation_logging = true` | ⚠️ Region-wide; logs contain prompt text. |
| `generation_model_id = "us.amazon.nova-lite-v1:0"` | Uses a cross-Region inference profile. The network stays private, but prompts may be processed in other regions (Design Room A). |

## Click-through
Prefer the console? [console-guide.md](console-guide.md) builds the same end state, step by step.

## Clean up
```bash
../scripts/teardown.sh
```
Lambda's VPC network interfaces can take 20–40 minutes to release. That's normal.

## Architecture pack
- [Solution report](architecture/solution-report.md) and its [interactive diagram](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.01-bedrock-private-access/architecture/solution-report.html): every service, the build phases and the real results
- [Diagram and trust boundaries](architecture/diagram.md)
- [ADR-001: endpoints vs NAT](architecture/adr-001-nat-vs-endpoints.md)
- [Threat notes](architecture/threat-notes.md)
- [Costs](COST.md)

## Troubleshooting
- **`ask` returns `AccessDeniedException` mentioning a VPC endpoint policy.** Apply with `-var strict_endpoint_policies=false` and run `verify.sh` again. If it then works, the strict policy is missing an action your region or model needs. Please open an issue with the error text.
- **`ask` returns `ValidationException` about the model.** Your region needs an inference profile for that model. Set `generation_model_id` to the `us.`/`eu.`/`apac.` profile ID.
- **IPAM error on apply:** this account and region already has an IPAM. Set `enable_ipam = false`.
- **Ingestion or `ask` fails with `ThrottlingException` / "Too many tokens per day" / 429.** Your account's Bedrock quotas are low or zero in this region. That's common on new accounts or accounts under review. Check **Service Quotas → Amazon Bedrock** ("tokens per day" for your model, and "requests per minute" for Titan Text Embeddings V2), and request an increase or ask AWS Support. A throttle that comes back *through* the private endpoint still proves the network path works.
- **The first `egress_test` in the BEFORE design says BLOCKED.** A brand-new NAT gateway can take a minute to pass traffic. `verify.sh` retries once.

## Status
**Test-deployed on 2026-12-13 in us-east-1** (default, break-it and BEFORE modes). The deploy found and fixed six bugs: IPAM tier, the Reachability internet path, Lambda timeouts, the analysis clean-up that blocked destroy, a false PASS in break-it mode, and Windows paths in `verify.sh`.

| Check | AFTER | BROKEN | BEFORE |
|---|---|---|---|
| Bedrock name resolves privately | ✅ 10.40.x | public IPs | public IPs |
| Internet from the app tier | ✅ BLOCKED | ✅ BLOCKED | ✅ REACHABLE |
| S3 through the gateway endpoint | ✅ 4 docs | ✅ | ✅ |
| Reachability: app → Bedrock endpoint | ✅ found | n/a | n/a |
| Reachability: app → internet | ✅ not found (`ENI_SG_RULES_MISMATCH`) | ✅ not found | ✅ found |
| `ask` | reached Bedrock through the endpoint (throttled) | ✅ `ConnectTimeoutError` | reached the public Bedrock endpoint through NAT (throttled) |

**Not shown in the test run:** knowledge base ingestion, a cited answer, and the model half of the AI teammate. The test account had a Bedrock quota of 0 (re-checked 2026-12-14 in us-east-1 and eu-west-1), so the limit was the account, not the lab. Check yours first with one tiny call:
`aws bedrock-runtime converse --model-id amazon.nova-lite-v1:0 --messages '[{"role":"user","content":[{"text":"Say OK"}]}]' --inference-config maxTokens=5` The partner PrivateLink and Traffic Mirroring options are in the Terraform but weren't run for the video.

**Teardown tested:** `terraform destroy` removed all 62 resources in about 23 minutes. Most of that was the app subnets waiting for AWS to release the Lambda network interfaces. A sweep of the account afterwards found nothing left.
