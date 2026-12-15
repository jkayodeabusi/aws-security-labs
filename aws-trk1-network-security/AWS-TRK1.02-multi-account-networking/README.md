# AWS-TRK1.02 · Connecting AWS Accounts and Regions Securely: Transit Gateway vs Cloud WAN vs VPC Lattice

**Interactive solution report:** [open it in your browser](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.02-multi-account-networking/architecture/solution-report.html) (architecture diagram, build phases and the real test results).

> [!NOTE]
> **What the recorded test run didn't show.** AWS Ops Agent for networking (preview, select Regions) wasn't run. Every other check passed, and Reachability Analyzer is the proof of the black-hole route.

**Episode:** Connecting AWS Accounts and Regions Securely: Transit Gateway vs Cloud WAN vs VPC Lattice
**Track 1 · Networking and Security · Block A** · _Halcyon Mutual is fictional._

Halcyon Mutual buys a rival: forty AWS accounts, three Regions, and the rival's main VPC uses **10.40.0.0/16, the same range as Halcyon's claims VPC**. On day one, traffic to the rival's services vanishes into a black hole. The Group CTO's sign-off sheet has seven lines, and this lab produces the evidence for each one.

> ⚠️ Billable. Read [COST.md](COST.md) first (default ≈ $0.35/hour), and run `scripts/teardown.sh` the same day.

## Services
| Line on the sheet | Service | What it does here |
|---|---|---|
| 1 · One backbone | **AWS Transit Gateway**, **AWS RAM** | A regional hub every VPC attaches to once, shared with other accounts through RAM |
| 1 · Find the black hole | **VPC Reachability Analyzer** (reuse) | Traces claims → rival quotes and names the blackhole route |
| 2 · Dev never reaches prod | Transit Gateway route tables; **AWS Cloud WAN** + **AWS Network Manager** (option) | Segments as separate routing domains, by route table (TGW) or by global policy (Cloud WAN) |
| 3 · Change it safely | Cloud WAN change sets + **Policy Dry Run** (option) | Shows what a policy version would change before it's live |
| 4 · Overlapping ranges talk | **Amazon VPC Lattice** | App-layer network by service name, with an IAM auth policy on every call |
| 5 · Services find each other | **AWS Cloud Map** + **Amazon ECS Service Connect** | ECS services call each other by short name (`quotes-api`) |
| 6 · The agent's tools | VPC Lattice services for **MCP tool servers** | Each tool has its own auth policy; only the agent's role may call the payout tool, and only from the prod VPC |
| 7 · See it working | **CloudWatch Network Flow Monitor** (option) | TCP flow performance between workloads, plus a network health indicator |
| AI teammate | **AWS Ops Agent for networking** (preview, console) | Investigates the black hole; Reachability Analyzer confirms |

Reused: Amazon EC2 (test servers), AWS Lambda (callers and tool servers), IAM. IPAM is reused conceptually (the ranges follow the [Halcyon address plan](../world/halcyon-mutual.md)); this lab doesn't create a pool.

## What you build
One VPC stands in for each "account", so the lab runs in a single account:

| VPC | Range | Owner · segment | Reached by |
|---|---|---|---|
| claims | 10.40.0.0/16 | Halcyon · prod | Transit Gateway; Lattice client |
| rival_policy | **10.40.0.0/16** | rival · prod | **VPC Lattice only** (same range as claims) |
| rival_quotes | 10.46.0.0/16 | rival · prod | Transit Gateway |
| dev | 10.45.0.0/16 | Halcyon · dev | Transit Gateway, dev route table |
| shared | 10.44.0.0/16 | Halcyon · shared | Transit Gateway; also runs the ECS Service Connect services |
| rival_west (option) | 10.47.0.0/16 in us-west-2 | rival · prod | Cloud WAN |

The **stress test** doesn't add a VPC: it re-tags the dev VPC's Cloud WAN attachment `segment=prod`, the way a mistake would happen in real life. The lab creates five VPCs in us-east-1, which is the whole default quota of five per Region. A default VPC counts against that quota, so see the quota check under Before you start.

The VPCs are private (no internet gateway) with two exceptions: the shared VPC gets two public subnets and an internet gateway for the Fargate tasks (`enable_service_connect`), and claims gets a NAT gateway when `enable_flow_monitor` is on. See [architecture/diagram.md](architecture/diagram.md).

## Before you start
- AWS CLI v2, Terraform ≥ 1.9, Python 3, a shell (Linux, macOS, WSL or Git Bash).
- For the Dry Run and Flow Monitor steps: `pip install --upgrade boto3` (the AWS CLI may not have those APIs yet).
- First ECS use in an account: if the apply fails with "Service Linked Role is not ready", run `terraform apply` again.
- **VPC quota:** the lab needs five free VPC slots in us-east-1. If the Region has a default VPC or any other VPC, `terraform apply` stops with `VpcLimitExceeded`. Check with `aws ec2 describe-vpcs --region us-east-1 --query 'length(Vpcs)'`, then request "VPCs per Region" = 10 in Service Quotas (free, usually approved within minutes) rather than deleting a VPC you use.
- An account where you can create VPCs, a Transit Gateway, VPC Lattice, Lambda and ECS. Cloud WAN needs Network Manager permissions.
- Optional: a second account or your Organization ARN for `share_principal`.

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # edit if you like; defaults work
terraform init
terraform apply                                # ~10 minutes (Cloud WAN adds 20-30)
```

## Prove it
```bash
scripts/verify.sh
```
| Check | Expected (default) | Exhibit |
|---|---|---|
| claims → rival quotes over the Transit Gateway | CONNECTED | |
| claims → dev (allowed by the security group) | NO_CONNECTION: the prod route table has no dev route | |
| Reachability Analyzer claims → rival quotes / claims → dev | path found / not found (`TGW_RTB_NO_ROUTE_TO_TGW_ATTACHMENT`) | |
| RAM share for the Transit Gateway | ACTIVE | B |
| Lattice: the service name resolves inside claims | a link-local address (169.254.171.x) | E |
| Lattice: unsigned call to the rival policy service | 403 (`no network-based policy allows the vpc-lattice-svcs:Invoke action`) | E |
| Lattice: signed call from the claims app | 200, answered from the other 10.40.0.0/16 VPC | E |
| Payout tool: agent / developer / claims app | 200 / 403 / 403 | G |
| ECS Service Connect: caller → `quotes-api` | a `quotes-api 200` log line | F |
| Cloud WAN (option): dev segment routes | only 10.45.0.0/16, no 10.40 or 10.47 | C |
| Flow Monitor (option): top flows claims → rival quotes | `10.40.x → 10.46.x:8080` under INTER_VPC with bytes, the path through both Transit Gateway attachments, round-trip time ≈ 0.8 ms (in microseconds), 0 retransmissions, 0 timeouts, HealthIndicator 0 | H |

## Break it (the day-one black hole)
```bash
terraform apply -var break_blackhole=true
scripts/verify.sh        # claims -> rival quotes now NO_CONNECTION; Reachability Analyzer: path not found,
                         # TGW_RTB_NO_ROUTE_TO_TGW_ATTACHMENT, and rt-prod shows 10.46.0.0/16 static blackhole (exhibit A)
terraform apply          # fix it
```
In the real incident, the static route was left pointing at an attachment that had since been deleted, which turns it into a blackhole route. The lab creates the blackhole route directly: same route state, same symptom.

## The stress test (needs Cloud WAN)
```bash
terraform apply -var enable_cloud_wan=true -var stress_mistag=true
scripts/verify.sh        # dev's attachment, now tagged segment=prod, waits in PENDING_ATTACHMENT_ACCEPTANCE;
                         # prod never learns 10.45.0.0/16 (exhibit I)
```
Terraform replaces dev's attachment to apply the new tag, and Cloud WAN holds the new one for acceptance because the prod segment requires it. Nobody accepts it, so it never joins prod. Apply without `stress_mistag` to put dev back.

## Change it safely (Dry Run, needs Cloud WAN)
```bash
scripts/verify.sh dryrun
```
Creates a new policy version that shares the shared-services segment with dev, waits for its change set, prints it, then runs the **Policy Dry Run** (`scripts/dryrun.py`) and prints the predicted routes per segment (exhibit D). Expected: dev gains `10.44.0.0/16 ADDED`, shared gains `10.45.0.0/16 ADDED`, prod `NO_CHANGES`. Nothing goes live: the LIVE policy version doesn't change. To apply the change: `terraform apply -var cloudwan_share_shared_with_dev=true`. Run `terraform apply` afterwards either way, so Terraform's view of the live policy is current.

## Before and after (the decision beat)
See [architecture/adr-001-tgw-vs-cloudwan.md](architecture/adr-001-tgw-vs-cloudwan.md): Transit Gateway vs Cloud WAN for the backbone, and Lattice vs PrivateLink for app-to-app traffic, with the cost lines.

## Optional parts
| Switch | Adds |
|---|---|
| `enable_service_connect` (default **true**) | Two public subnets + an internet gateway in the shared VPC, Cloud Map namespace `claims.internal`, two Fargate services |
| `enable_cloud_wan` | Global network, core network (edges in `cloudwan_regions`), prod/dev/shared segments, rival-west VPC in us-west-2 |
| `cloudwan_regions` | Add `"eu-west-1"` for the episode's three Regions (+$0.50/hour) |
| `stress_mistag` | Re-tags dev's Cloud WAN attachment `segment=prod` (needs Cloud WAN) |
| `enable_flow_monitor` | NAT gateway in claims, the Flow Monitor agent on the probe (Systems Manager), a scope and a monitor claims → rival quotes |
| `share_principal` | Shares the Transit Gateway with an Organization, OU or account |

### Flow Monitor (exhibit H)
```bash
terraform apply -var enable_flow_monitor=true
scripts/verify.sh flows   # ~20 minutes after the agent installs; if empty, wait and re-run
```
Terraform installs the agent on the claims probe (Systems Manager association `halcyon-trk102-flow-monitor-agent`), creates a scope for this account and Region, and a monitor from the claims VPC to the rival_quotes VPC. The probe sends traffic to rival quotes every 10 seconds. `verify.sh flows` prints the top flows by bytes, round-trip time and retransmissions. In the console: CloudWatch → Network Monitoring → **Flow Monitor** → the monitor, for the same flows and the **network health indicator**.

With the option on, the probe runs as `t4g.micro` (1 GiB) instead of `t4g.nano`: on 0.5 GiB the agent install is killed for running out of memory while `dnf` loads the package list. If the probe already existed when you turned the option on, it may take a while to register with Systems Manager through the new NAT route; rebooting it speeds that up. If your default `python` has an older boto3, point the script at a newer one: `PY=/path/to/python scripts/verify.sh flows`.

### Ops Agent for networking (preview, console only)
AWS Ops Agent → your Agent Space → add the **Networking** specialist (preview, select Regions; check yours is supported). With `break_blackhole = true` deployed, ask it why the claims probe can't reach the rival quotes server, then confirm its answer with the Reachability Analyzer result (exhibit J).

## Click-through
[console-guide.md](console-guide.md) builds the same thing by hand.

## Clean up
```bash
scripts/teardown.sh
```
Destroys everything and sweeps us-east-1, us-west-2 and eu-west-1 for anything still tagged `Episode=AWS-TRK1.02`. Cloud WAN and Lambda VPC interfaces can each take 20+ minutes to delete.

## Architecture pack
- [Solution report](architecture/solution-report.md) and its [interactive diagram](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.02-multi-account-networking/architecture/solution-report.html): every service, the build phases and the real results
- [architecture/diagram.md](architecture/diagram.md)
- [architecture/adr-001-tgw-vs-cloudwan.md](architecture/adr-001-tgw-vs-cloudwan.md)
- [architecture/threat-notes.md](architecture/threat-notes.md)

## Troubleshooting
- **Lattice call returns `NO_CONNECTION`:** the VPC association may still be creating, or the caller security group lacks 443 to the `com.amazonaws.<region>.vpc-lattice` prefix list.
- **Signed call returns 403:** both the service network policy and the service policy must allow the role, and the role needs `vpc-lattice-svcs:Invoke`. IAM changes can take a minute to apply.
- **No `quotes-api 200` line:** check both ECS services are RUNNING (the first image pull takes a minute or two).
- **`get-network-routes` returns nothing:** the core network edges may still be provisioning; wait until the core network state is AVAILABLE.

## Status
**Test-deployed 2026-12-14** in us-east-1 + us-west-2, then torn down. `verify.sh` passed in every mode:

| Mode | Result |
|---|---|
| default | 11 passed, 0 failed |
| `break_blackhole` | 11 passed, 0 failed (the black hole found and named) |
| `enable_cloud_wan` | 12 passed, 0 failed |
| `enable_cloud_wan` + `stress_mistag` | 14 passed, 0 failed |
| `verify.sh dryrun` | change set READY_TO_EXECUTE; Dry Run predicted dev `10.44.0.0/16 ADDED`, prod `NO_CHANGES` |
| `enable_flow_monitor` | 11 passed, 0 failed; agent installed, monitor ACTIVE, agent reports accepted (HTTP 200 every ~30 s) |

**Flow Monitor, tested 2026-12-14:** flows showed about 20 minutes after the agent installed: one top contributor, probe → quotes server on port 8080, under INTER_VPC (not TRANSIT_GATEWAY), its path through the claims and rival_quotes Transit Gateway attachments, plus the monitor's CloudWatch metrics (DataTransferred, RoundTripTime, Retransmissions, Timeouts, HealthIndicator). Round-trip time and retransmissions have no top contributors for traffic this light; the CloudWatch metrics carry them. An earlier run the same day still had no flows after 35 minutes, so if `verify.sh flows` is empty, wait and re-run. Queries can cover at most 1 hour. The Ops Agent preview (console only) was not run for the video. Cloud WAN took 40 minutes to create and 13 to delete. The first destroy pass usually stops on a VPC Lattice target-group detach; `scripts/teardown.sh` retries once by itself.
