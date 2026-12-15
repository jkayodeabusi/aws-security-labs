# AWS-TRK1.03 · AWS Hybrid Connectivity with Failover: Direct Connect, Site-to-Site VPN and Route 53 Resolver

**Interactive solution report:** [open it in your browser](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.03-hybrid-failover/architecture/solution-report.html) (architecture diagram, build phases and the real test results).

> [!NOTE]
> **What the recorded test run didn't show.** Knowledge Base indexing of the archive and the model-written failover timeline: the test account's Bedrock quota was 0, so both returned 429. The archive sync over the link and the code-built timeline (every line citing its log entry) are complete. With Bedrock quota in your account, the same scripts produce them: check **Service Quotas → Amazon Bedrock → tokens per day** before you deploy.

**Episode:** AWS Hybrid Connectivity with Failover
**Track 1 · Networking and Security · Block A** · _Halcyon Mutual is fictional._

Halcyon Mutual's claims archive lives on a mainframe in its data centre. At 16:00 the carrier says the fibre will be cut at 22:00. The Head of Claims Operations wants to know, hour by hour, whether claims will keep flowing, and wants proof before the cut. This lab builds the link, the backup, hybrid DNS and the test, and produces the evidence.

> ⚠️ Billable. Read [COST.md](COST.md) first (≈ $1.45/hour with every option on), and run `scripts/teardown.sh` the same day.

## Services
| The clock | Service | What it does here |
|---|---|---|
| 16:30 · What is the link? | **AWS Direct Connect** (gateway + transit gateway association) | The primary path. The gateway is real; a transit VIF needs a physical connection, so it's configuration only |
| 17:00 · What carries the claims tonight? | **AWS Site-to-Site VPN** | Two IPsec tunnels to two AWS endpoints, a BGP session on each |
| 18:00 · Which path wins? | **AWS Transit Gateway** (reuse) | Data-centre routes arrive here. For the same prefix, Direct Connect beats VPN; between the tunnels, the shorter AS path wins |
| 19:30 · Will the names resolve? | **Route 53 Resolver** endpoints, forwarding rule, private zone, query logs | `halcyon.internal` goes to the data-centre DNS over the VPN; the data centre resolves `aws.halcyon.internal` through the inbound endpoint |
| 20:00 · Forty accounts | **Route 53 Profiles** + **AWS RAM** | One bundle (rule + zone) any VPC or account can associate |
| 20:30 · The archive in the AI | Lambda + S3 + **Amazon Bedrock Knowledge Bases** (gated) | Documents copied over the link into S3, the Knowledge Base's data source |
| 22:00 · The stress test | `scripts/failover.sh` | Tunnel 1 is cut while a reader calls the archive once a second |
| 22:05 · The AI teammate | `scripts/failover_timeline.py` + Bedrock | Code builds the timeline from the logs; the model writes it up, citing every line |

Reused: Amazon EC2 (the simulated router), AWS Lambda, Amazon S3, CloudWatch Logs, IAM, Systems Manager.

## What you build
| Piece | Range | Notes |
|---|---|---|
| Simulated data centre | 172.16.0.0/16 | A VPC with an internet gateway (its "internet line") and one Ubuntu router at 172.16.1.10: strongSwan, FRR (AS 65010), dnsmasq, and the archive on port 8080. **Never** peered or attached to the transit gateway: the VPN is its only way in |
| Claims VPC | 10.40.0.0/16 | Private subnets only; transit gateway attachment; Resolver endpoints (inbound on 10.40.10.53 and 10.40.11.53); the claims reader and archive sync functions |
| Dev VPC | 10.45.0.0/16 | No route to the data centre, no rule of its own: its DNS comes from the Route 53 Profile |
| Transit gateway | AS 64520 | VPC, VPN and (option) Direct Connect gateway attachments |
| VPN tunnels | 169.254.21.0/30, 169.254.22.0/30 | IKEv2, BGP hold timer 30 s; tunnel 2's routes are prepended three times |

See [architecture/diagram.md](architecture/diagram.md) and the interactive [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.03-hybrid-failover/architecture/solution-report.html).

## Before you start
- AWS CLI v2, Terraform ≥ 1.9, Python 3 with **boto3** (`pip install boto3`; or point the scripts at a Python that has it: `PY=/path/to/python scripts/verify.sh`).
- A shell: Linux, macOS, WSL or Git Bash.
- An account where you can create VPCs, a transit gateway, a Site-to-Site VPN, Route 53 Resolver endpoints and Profiles, Lambda and EC2.
- For the Knowledge Base option: Bedrock model access **and quota** for Titan Text Embeddings V2 in the Region.

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # edit the gates if you like
terraform init
terraform apply                                # ~10 minutes; +4 minutes with enable_dx_resources
```
The router installs its packages and brings both tunnels up about 3–5 minutes after the apply finishes.

## Prove it
```bash
scripts/verify.sh
```
Tested on 2026-12-14 in us-east-1 (every gate on):

| Check | Result | Exhibit |
|---|---|---|
| Both tunnels UP, BGP routes accepted | PASS: tunnel 1 UP 1 route, tunnel 2 UP 1 route | B |
| Transit gateway reaches 172.16.0.0/16 through the VPN | PASS: propagated from the VPN attachment | C |
| Tunnel 2 advertises a longer AS path | PASS: `65010 65010 65010` prepended on tunnel 2 only | C |
| `archive.halcyon.internal` resolves from AWS and the record reads | PASS: 172.16.1.10, CLM-1001 read in single-digit milliseconds | D |
| The data centre resolves `claims-api.aws.halcyon.internal` | PASS: 10.40.10.100, through the inbound endpoint | D |
| Resolver query log line for the archive name | PASS | E |
| Dev VPC (no rule, no route) resolves both names | PASS: through the Profile | F |
| Profile in a RAM share | PASS: 2 resources in the Profile | F |
| Direct Connect gateway associated with the transit gateway | PASS: allowed prefix 10.40.0.0/16 | A |
| Archive documents copied over the link into S3 | PASS: 3 documents | G |
| Knowledge Base ingestion | FAIL in the test account: Bedrock answered 429 (the account's model quota is 0). With quota, the same script ingests and retrieves | G |

## The stress test (22:00)
```bash
scripts/failover.sh
```
The claims reader reads the archive once a second for 150 seconds. At +20 s the router drops all traffic to and from tunnel 1's AWS endpoint, like a fibre cut: no goodbye messages, so BGP's hold timer and dead-peer detection decide when the routes move. Then tunnel 1 is restored. The script writes:
- `evidence/H-failover-timeline.md`: built by code, every line citing a reader result, a tunnel log event or a telemetry snapshot, with the measured gap
- `evidence/I-model-writeup.md`: the model's plain-language write-up, citing the line IDs (or "model step skipped" if Bedrock refuses)

Tested on 2026-12-14:

| Time (UTC) | What happened | Source |
|---|---|---|
| 23:57:59.9 | last good read before the cut | reader |
| 23:58:00.6 | tunnel 1 cut on the router | failover.sh |
| 23:58:02.9 | first failed read | reader |
| 23:58:06 → 23:58:36 | AWS sends a dead-peer-detection request, then 3 retransmits, 10 s apart | VPN tunnel log |
| **23:58:45.9** | **first good read after the cut, on tunnel 2** | reader |
| 23:58:46.1 | AWS: "DPD timed out after 3 retransmits" | VPN tunnel log |
| 23:58:53 | telemetry: tunnel 1 DOWN, 0 routes | VPN telemetry |
| 00:00:55 | after the restore, the router re-establishes tunnel 1 (IKE_SA_INIT, IKE_AUTH, Phase 1 and 2 SAs) | VPN tunnel log |

**Measured gap: 46.1 seconds** (45 of 150 reads failed). Claims kept flowing through the cut, after one 46-second pause. That's the number the episode quotes, and the reason a Direct Connect pair with BFD exists. Exhibit I (the model's write-up) wasn't captured in the test account: Bedrock answered "Too many tokens per day" (the account's model quota is 0), so the code timeline stands on its own.

## Optional parts
| Switch | Default | Adds |
|---|---|---|
| `enable_dx_resources` | false | Direct Connect gateway + association with the transit gateway (a billed attachment; 4–20 minutes each way) |
| `enable_profile` | true | Route 53 Profile with the rule and the zone, associated with the dev VPC, shared with RAM |
| `profile_share_principal` | "" | An account ID or Organization ARN to share the Profile with |
| `enable_archive_sync` | true | The archive copy in S3 and the sync function |
| `enable_archive_kb` | false | Knowledge Base on S3 Vectors over the archive copy (needs Bedrock quota) |

## Click-through
[console-guide.md](console-guide.md) builds the same thing by hand, including the transit VIF settings you'd use with a real circuit.

## Clean up
```bash
scripts/teardown.sh
```
Destroys everything, then sweeps for anything still tagged `Episode=AWS-TRK1.03` and checks for VPN connections, Resolver endpoints and Direct Connect gateways by name. Lambda's VPC network interfaces can take ~20 minutes to release.

## Architecture pack
- [Solution report](architecture/solution-report.md) and its [interactive diagram](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.03-hybrid-failover/architecture/solution-report.html): every service, the build phases and the real results
- [architecture/diagram.md](architecture/diagram.md)
- [architecture/adr-001-dx-plus-vpn.md](architecture/adr-001-dx-plus-vpn.md)
- [architecture/threat-notes.md](architecture/threat-notes.md)

## Troubleshooting
- **Tunnels stay DOWN:** give the router 5 minutes, then check `/var/log/halcyon-router.log` and `swanctl --list-sas` through Session Manager. The security group must allow UDP 500 and 4500 from both tunnel outside IPs.
- **BGP up, but the reader times out:** check that the claims route table sends 172.16.0.0/16 to the transit gateway, and that the router answers from 172.16.1.10 (FRR's `set src` route-map).
- **DNS check fails right after apply:** Resolver rules and Profile associations take a minute or two to apply.
- **Security group description errors:** EC2 accepts only a limited character set in descriptions (no apostrophes).
