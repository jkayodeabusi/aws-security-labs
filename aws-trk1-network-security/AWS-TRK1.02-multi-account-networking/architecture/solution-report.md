# AWS-TRK1.02 · Connecting AWS Accounts and Regions Securely: Transit Gateway vs Cloud WAN vs VPC Lattice

**Solution report** · status: **lab tested 2026-12-14** (us-east-1 + us-west-2), torn down · **closed 2026-12-15** · exhibits A–I are real output in `evidence/`; J (Ops Agent, preview) was not run and is named as an option

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer that has just bought a rival (fictional) |
| **Who asks (The Hearing)** | the Group CTO, the day the deal closes. Inner shape: a sign-off sheet with seven lines |
| **The problem** | about forty AWS accounts in three Regions; the rival's main VPC uses 10.40.0.0/16, the same range as Halcyon's claims VPC; on day one, traffic to the rival's quotes service disappears into a black hole |
| **What must stay true** | dev never reaches prod; routing changes are previewed before they go live; services in overlapping ranges can still talk, securely; only the claims agent can call the payout tool |
| **Track and tags** | Track 1 · Block A · The Network |

---

## 1. The business scenario

The acquisition brings two companies' networks together at once:
- **Two sets of environments.** Both companies have prod and dev accounts, and nobody wants a dev workload one route away from production.
- **Overlapping address ranges.** The rival's main VPC and Halcyon's claims VPC are both 10.40.0.0/16. No IP route can tell them apart.
- **Three Regions.** Two in the US and one in Europe, so per-Region route tables would have to be kept in step by hand.
- **An AI claims agent** that calls tool servers, one of which can authorise a payout.

The CTO won't sign the integration off until each line of the sheet has evidence:

| Line | The question |
|---|---|
| 1 · One backbone | Can every account reach what it should through one hub, and why did traffic vanish on day one? |
| 2 · Dev never reaches prod | Is there any route from dev to prod, in any Region? |
| 3 · Change it safely | What will a routing change do before it's live? |
| 4 · Overlapping ranges talk | How does claims call the rival's policy service when both use 10.40.0.0/16? |
| 5 · Services find each other | How do container services find each other without hard-coded IPs? |
| 6 · The agent's tools | Who can call the payout tool? |
| 7 · See it working | How do we know the network is healthy, and who investigates when it isn't? |

## 2. Day one, step by step

1. The claims probe sends traffic to the rival's quotes service through the **Transit Gateway**. In the incident it vanishes.
2. **Reachability Analyzer** traces the path from configuration, without sending a packet: no path, `TGW_RTB_NO_ROUTE_TO_TGW_ATTACHMENT`. The prod route table holds a static **blackhole** route for 10.46.0.0/16.
3. The hub is shared with the acquired accounts through **AWS RAM**, with auto-accept off.
4. Segments by route table: rt-prod has no dev route, so claims → dev fails even though the security group allows it.
5. For three Regions, **Cloud WAN** segments do the same job from one policy document. The dev segment's only route is its own.
6. Before a policy change goes live, the **Policy Dry Run** shows which routes it adds, per segment.
7. The rival's policy service sits in the overlapping range, so it's not on the backbone at all. **VPC Lattice** carries the call by name, and every request is signed and checked.
8. Inside the shared VPC, **ECS Service Connect** and **Cloud Map** let one service call another by short name.
9. The claims agent's tools are Lattice services. Only the agent's role, from the claims VPC, can call the payout tool.
10. **Network Flow Monitor** measures the real flows and reports a network health indicator.
11. The stress test: dev's Cloud WAN attachment is tagged `segment=prod` by mistake. Prod requires acceptance, so it waits and never joins.

## 3. Architecture

```mermaid
flowchart LR
  subgraph global["Global (option)"]
    cwan["④ Cloud WAN core network<br/>segments prod · dev · shared"]
    dry["⑤ Change set + Policy Dry Run"]
  end
  subgraph use1["Region us-east-1"]
    subgraph claims["claims 10.40.0.0/16 · prod"]
      probe["① Claims probe (EC2)"]
      callers["Lambda callers<br/>claims app · agent · developer"]
    end
    subgraph rq["rival_quotes 10.46.0.0/16"]
      quotes["Quotes server :8080"]
    end
    subgraph rp["rival_policy 10.40.0.0/16 (SAME RANGE)"]
      pol["Policy server"]
    end
    subgraph dev["dev 10.45.0.0/16"]
      dsrv["Dev server"]
    end
    subgraph shared["shared 10.44.0.0/16"]
      ecs["⑦ ECS Service Connect"]
      map["Cloud Map claims.internal"]
    end
    ram["AWS RAM"]
    tgw{{"② Transit Gateway<br/>rt-prod · rt-dev · rt-shared"}}
    lat[["⑥ VPC Lattice service network<br/>AWS_IAM"]]
    tools["⑧ MCP tool servers<br/>lookup · history · payout"]
    ra["③ Reachability Analyzer"]
    fm["⑨ Network Flow Monitor"]
    ops["Ops Agent for networking (preview)"]
  end
  subgraph usw2["Region us-west-2"]
    west["rival_west 10.47.0.0/16"]
  end
  probe --> tgw --> quotes
  tgw -. "no route in rt-prod" .-x dsrv
  tgw --> ecs
  ram -.-> tgw
  callers -- "HTTPS · SigV4" --> lat --> pol
  lat --> tools
  ecs --> map
  cwan --- probe & dsrv & west
  cwan --> dry
  probe -. "agent reports" .-> fm
  ops -. "confirmed by" .-> ra
```

**Read it as two layers, not one network:**
- **The backbone (IP):** Transit Gateway in the home Region, or Cloud WAN across Regions. Segments decide who has a route to whom.
- **The app layer (names):** VPC Lattice. It doesn't need routes between VPCs, so it works across overlapping ranges, and it checks identity on every request.

The interactive version ([open it in your browser](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.02-multi-account-networking/architecture/solution-report.html)) draws the same architecture with the official AWS icons. You can show each layer, each line of the sign-off sheet, or play day one exhibit by exhibit, with the real lab result on every service.

## 4. Every service and its job

| Service | Its job at Halcyon | What it stops | The one setting |
|---|---|---|---|
| **Transit Gateway** (taught) | a Regional hub every VPC attaches to once | dev reaching prod; a mesh of peerings | default association and propagation off; one route table per segment |
| **AWS RAM** (taught) | shares the hub with the acquired accounts | copying the network into every account; strangers attaching | auto-accept shared attachments off |
| **Reachability Analyzer** (reused) | names the component that stops a path | hours of guessing which route ate the traffic | source and destination ENI, port |
| **Cloud WAN + Network Manager** (taught, option) | one global network from one policy; segments across Regions; attachments placed by tag | prod and dev routes drifting apart across Regions | prod segment `require-attachment-acceptance` |
| **Policy Dry Run** (taught, option) | predicts a policy version's routing impact | a change that silently cuts or opens a path | run it once the change set is READY_TO_EXECUTE |
| **VPC Lattice** (taught) | app-to-app calls by service name, across overlapping ranges | anonymous, other-account or unnamed-role calls | auth type AWS_IAM on the service network and each service |
| **Cloud Map + ECS Service Connect** (taught) | container services find each other by short name | hard-coded IPs | same namespace on both services |
| **MCP tool servers on Lattice** (AI) | the claims agent's tools, one auth policy each | a developer authorising a payout | payout: agent role only, `aws:SourceVpc` = claims VPC |
| **Network Flow Monitor** (taught, option) | TCP flow performance and a network health indicator | guessing whether the network or the app is at fault | scope for the account; monitor claims → rival_quotes |
| **Ops Agent for networking** (AI, preview) | investigates the black hole, proposes the cause | — | Networking specialist in an Agent Space |
| EC2, Lambda, IAM (reused) | test servers, signed callers, tool servers | — | — |

## 5. Design rules (what people get wrong)

1. **No IP route can tell two identical ranges apart.** The rival's 10.40.0.0/16 stays off the backbone and Lattice carries the calls. Anything that needs plain IP between the two (a database replica, an app that can't sign requests) still needs one side re-addressed.
2. **Lattice's service-network *VPC endpoint* needs non-overlapping ranges.** A *VPC association* doesn't, and that's what the lab uses.
3. **A static route to a deleted attachment becomes a blackhole route,** and the Transit Gateway drops the traffic without telling anyone. That's the day-one incident.
4. **Turn off default route table association and propagation** on a shared Transit Gateway, or every new attachment lands in one flat table.
5. **Every Lattice call is checked twice:** by the service network policy and by the service's own policy. Both must allow the role, and the role needs `vpc-lattice-svcs:Invoke`.
6. **The agent's reach is a network decision.** Which tools it may call lives in auth policies, in one place, not in its prompt.
7. **Cloud WAN costs money before any traffic:** $0.50 per core network edge-hour, about $1,095 a month for three Regions (check before quoting). With one or two Regions, a Transit Gateway is simpler and cheaper.
8. **The Dry Run is advisory.** Deploying a change set doesn't wait for it, so it has to be a step in the change process.
9. **Network Flow Monitor classifies cross-VPC traffic through a Transit Gateway as `INTER_VPC`,** not `TRANSIT_GATEWAY`; the path shows the attachments. Data took about 20 minutes to appear, and queries cover at most one hour.

## 6. The AI features

**A · The claims agent's tools, behind auth policies** (AI as the asset)
- Three MCP-shaped tool servers (policy lookup, claim history, authorise payout), each a Lattice service with its own auth policy.
- Policy lookup allows the claims app and the agent; claim history allows only the agent. The payout tool allows only the agent's role, and only from the claims VPC.
- Lab result: agent **200**, developer **403**, claims app **403**.
- Not covered: a guardrail or human approval for payouts above a limit. That's an application control.

**B · Ops Agent for networking** (AI as the teammate, preview)
- With the black hole deployed, ask it why the claims probe can't reach rival quotes.
- Its finding is checked against Reachability Analyzer before anyone acts: **the AI proposes, a deterministic tool confirms.**
- Not run for the video (preview, select Regions). The script names it as an option and shows Reachability Analyzer's real finding (A) instead.

## 7. The stress test: a dev VPC tagged as prod

1. Cloud WAN is on, with prod, dev and shared segments.
2. Dev's attachment is re-tagged `segment=prod`, the way a mistake would happen in real life. Terraform replaces the attachment to apply the tag.
3. The prod segment requires acceptance, so the new attachment waits in `PENDING_ATTACHMENT_ACCEPTANCE`.
4. Nobody accepts it. Prod's routes are 10.40, 10.44 and 10.47 before and during the test: dev's 10.45 never arrives.

## 8. The sign-off lines and their exhibits

| Line | Build | Deliverable | Exhibit · real result |
|---|---|---|---|
| 1 · One backbone | Transit Gateway, three route tables, RAM share, Reachability Analyzer | one hub; the black hole named | **A** `NetworkPathFound=False`, `TGW_RTB_NO_ROUTE_TO_TGW_ATTACHMENT`, rt-prod 10.46.0.0/16 blackhole · **B** share ACTIVE, auto-accept disabled |
| 2 · Dev never reaches prod | rt-dev / rt-prod; Cloud WAN segments (option) | no route from dev to prod | **C** dev segment: 10.45.0.0/16 only · **I** mis-tag held, prod unchanged |
| 3 · Change it safely | policy version 3, change set, Dry Run | impact known before it's live | **D** dev +10.44 ADDED, shared +10.45 ADDED, prod NO_CHANGES |
| 4 · Overlapping ranges talk | Lattice service network, policy service, signed callers | a call across the same range, by name | **E** name → 169.254.171.32; unsigned 403; signed 200 |
| 5 · Services find each other | Cloud Map `claims.internal`, two Fargate services | a call by short name | **F** quotes-caller → quotes-api 200 |
| 6 · The agent's tools | three tool servers as Lattice services | payout limited to the agent | **G** agent 200 · developer 403 · claims app 403 |
| 7 · See it working | Network Flow Monitor; Ops Agent (preview) | measured flows, a confirmed cause | **H** 18,656 bytes, via both TGW attachments, RTT 783.5 µs, 0 retransmissions, HealthIndicator 0 · **J** Ops Agent: preview, not run |

The verdict rests on **C, E and I** (said as exhibits one, two, three).

## 9. The lab

`labs/aws-security-labs/aws-trk1-network-security/AWS-TRK1.02-multi-account-networking/`: Terraform, `scripts/verify.sh` (default, `dryrun` and `flows` modes), `scripts/teardown.sh`, a console guide, `COST.md` and the architecture pack (diagram, ADR-001 Transit Gateway vs Cloud WAN, threat notes).

One VPC stands in for each "account", so it runs in a single account. It needs five free VPC slots in us-east-1 (the default VPC counts against the quota of five).

| Mode | Result, 2026-12-14 |
|---|---|
| default | 11 passed, 0 failed |
| `break_blackhole` | 11 passed (the black hole found and named) |
| `enable_cloud_wan` | 12 passed |
| `enable_cloud_wan` + `stress_mistag` | 14 passed |
| `verify.sh dryrun` | change set READY_TO_EXECUTE, Dry Run as in exhibit D |
| `enable_flow_monitor` | 11 passed; flows after ~20 minutes |

**Cost gates:** `enable_cloud_wan` (about $1.30 an hour with two edges), `cloudwan_regions` (+$0.50 an hour per extra edge), `enable_flow_monitor` (a NAT gateway plus Flow Monitor charges), `enable_service_connect` (on by default; Fargate). The default lab is about $0.35 an hour. Check the rates before quoting, and tear it down the same day.

## 10. Still to decide or check
- Ops Agent for networking (preview) wasn't run for the video (decision 2026-12-15). Try it in a supported Region; Reachability Analyzer remains the proof.
- Re-check every us-east-1 price on the AWS pricing pages before the edit.
- The rival's 10.40.0.0/16 is left as a debt for IP-level traffic. The episode says so as its honest limit.

## Sources
- [How Transit Gateway works](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html)
- [Cloud WAN policy Dry Run](https://docs.aws.amazon.com/network-manager/latest/cloudwan/cloudwan-policy-dry-run.html) · [policy versions and change sets](https://docs.aws.amazon.com/network-manager/latest/cloudwan/cloudwan-policy-version-view.html)
- [What is VPC Lattice](https://docs.aws.amazon.com/vpc-lattice/latest/ug/what-is-vpc-lattice.html) · [Zero-trust networking for agentic AI with VPC Lattice (AWS blog)](https://aws.amazon.com/blogs/networking-and-content-delivery/zero-trust-networking-for-agentic-ai-with-amazon-vpc-lattice/)
- [Network Flow Monitor metrics](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-NetworkFlowMonitor-cw-metrics.html)
- [AWS Ops Agent for networking (preview), What's New](https://aws.amazon.com/about-aws/whats-new/2026/12/announcing-aws-ops-agent-for-networking-preview/)
- Pricing (check before quoting): [Transit Gateway](https://aws.amazon.com/transit-gateway/pricing/) · [Cloud WAN](https://aws.amazon.com/cloud-wan/pricing/) · [VPC Lattice](https://aws.amazon.com/vpc/lattice/pricing)
