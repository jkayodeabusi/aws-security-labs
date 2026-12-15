# AWS-TRK1.03 · AWS Hybrid Connectivity with Failover: Direct Connect, Site-to-Site VPN and Route 53 Resolver

**Solution report** · status: built and tested on 2026-12-14 · 10 of 11 checks pass (Bedrock ingestion blocked by account quota) · measured failover gap 46.1 s

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | the Head of Claims Operations. Inner shape: the clock, from 16:00 (the carrier's notice) to 22:00 (the fibre cut) |
| **The problem** | the claims archive lives on a mainframe in Halcyon's data centre; the carrier will cut the fibre tonight; the archive's names only resolve on the data centre's DNS |
| **What must stay true** | claims keep reading the archive through the cut; names resolve on both sides; the failover is measured, not promised |
| **Track and tags** | Track 1 · Block A · The Network |

---

## 1. The business scenario

About 2,000 archive reads an hour come from the claims systems in AWS. They reach the mainframe over one circuit. At 16:00 the carrier says the fibre will be cut at 22:00 for repairs. Claims Operations asks, hour by hour, whether the claims will keep flowing, and wants proof before the cut.

## 2. The clock, step by step

1. **16:30 · What is the link?** The primary path is **Direct Connect**: a transit virtual interface (VIF) at a Direct Connect location, a **Direct Connect gateway**, then the **transit gateway**.
2. **17:00 · What carries the claims tonight?** A **Site-to-Site VPN**: two IPsec tunnels to two AWS endpoints, each with its own **BGP** session.
3. **18:00 · Which path wins?** The most specific prefix wins first. For the same prefix, the transit gateway prefers Direct Connect over VPN. Between the two tunnels, the router prepends its AS path on tunnel 2, so tunnel 1 carries the traffic.
4. **19:00 · Is one link enough?** The Direct Connect **Resiliency Toolkit**: high resiliency is 99.9%, maximum is 99.99%, and only with separate devices and locations.
5. **19:30 · Will the names resolve?** A **Resolver outbound endpoint** and a forwarding rule send `halcyon.internal` to the data-centre DNS over the VPN. An **inbound endpoint** answers AWS names for the data centre. **Query logging** records every lookup.
6. **20:00 · Forty accounts, one DNS setup.** A **Route 53 Profile** bundles the rule and the private hosted zone, and **RAM** shares it.
7. **20:30 · The archive in the AI.** Archive documents are copied over the link into S3, and a **Bedrock Knowledge Base** cites them.
8. **22:00 · The stress test.** Tunnel 1 is killed while a reader calls the archive once a second.
9. **22:05 · The AI teammate.** Code builds the failover timeline from the tunnel logs and the reader's results; the model writes it up, each line citing a log entry.

## 3. Architecture

```mermaid
flowchart LR
  subgraph dc["Halcyon data centre (simulated by a VPC in the lab)"]
    router["② Router: strongSwan + FRR, AS 65010"]
    dns["Data-centre DNS · halcyon.internal"]
    archive[("Claims archive · :8080")]
  end
  subgraph dxbox["Direct Connect (configuration only)"]
    dxgw["① Direct Connect gateway"]
  end
  vpn["② Site-to-Site VPN · 2 tunnels · BGP"]
  subgraph region["Region us-east-1"]
    tgw{{"③ Transit gateway"}}
    subgraph vpc["Claims VPC · 10.40.0.0/16"]
      reader["⑧ Claims reader (Lambda)"]
      out["④ Resolver outbound endpoint"]
      inb["Resolver inbound endpoint"]
      sync["Archive sync (Lambda)"]
    end
    prof["⑥ Route 53 Profile"]
    ram["AWS RAM"]
    cwl[("⑤ CloudWatch Logs<br/>tunnel + query logs")]
    ai["⑨ AI teammate: failover timeline"]
    s3[("Archive copy · S3")]
    kb["Bedrock Knowledge Base"]
  end
  router -. "transit VIF (config)" .-> dxgw -.-> tgw
  router -- "tunnel 1 (preferred) + tunnel 2" --> vpn --> tgw --> reader
  router --- archive
  router --- dns
  out -- "forward halcyon.internal" --> dns
  ram -.-> prof --> out
  vpn --> cwl
  out --> cwl --> ai
  sync --> s3 --> kb
```

**Read it as two paths and one name system.** Direct Connect is the primary path and the VPN is the backup, and BGP decides between them. DNS has to work across both sides whichever path is live.

The interactive version ([open it in your browser](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.03-hybrid-failover/architecture/solution-report.html)) draws the same architecture with the official AWS icons. It lets you show each path, each build phase, or play the clock from 16:30 to the cut.

## 4. Every service and its job

| Service | Its job at Halcyon | What it stops | The one setting |
|---|---|---|---|
| **Direct Connect** (taught) | the primary private circuit: transit VIF → Direct Connect gateway → transit gateway | internet-path latency and jitter | allowed prefixes on the gateway association; BFD on the router |
| **Site-to-Site VPN** (taught) | the backup: two tunnels, two AWS endpoints, BGP on each | one endpoint's maintenance taking the link down | dynamic routing; tunnel logs on |
| **Route 53 Resolver** (taught): endpoints, rules, query logs | names resolve both ways; every lookup logged | names that only resolve on one side | forwarding rule `halcyon.internal` → data-centre DNS |
| **Route 53 Profiles** (taught) | one bundle of rules and zones for every VPC | forty accounts wiring DNS by hand | Profile associated with the VPC; RAM share |
| **Transit Gateway** (reused) | the hub where data-centre routes arrive | — | same prefix: Direct Connect beats VPN |
| **AWS RAM** (reused) | shares the Profile | — | named principals |
| **Bedrock Knowledge Bases** (AI) | answers from the archive copy, with citations | — | S3 data source |
| EC2, Lambda, S3, CloudWatch Logs (reused) | the simulated router, the reader, the archive copy, the logs | — | — |

## 5. Design rules (what people get wrong)

1. **Most specific prefix wins first.** A VPN that advertises a more specific prefix than Direct Connect pulls traffic off Direct Connect, and the return path can become asymmetric.
2. **For the same prefix, the transit gateway prefers Direct Connect gateway routes over VPN routes.** The VPN route only appears when Direct Connect stops advertising.
3. **Inside one VPN, BGP picks the tunnel.** Prepend the AS path on the backup tunnel so the choice is deliberate.
4. **VPN failover is slower than Direct Connect with BFD.** It waits for the BGP hold timer and dead-peer detection. That's why this episode measures the gap instead of quoting one.
5. **Resolver endpoints bill every hour:** $0.125 per IP, at least two IPs each (check before quoting). One pair in a shared VPC, shared through a Profile, beats a pair in every VPC.
6. **A Knowledge Base can't crawl a private data centre.** Copy the documents over the link into S3 and use S3 as the data source.
7. **99.99% needs separate devices and locations,** per the Resiliency Toolkit. A VPN backup bridges the gap until a second circuit lands.

## 6. The AI features

**A · The archive in the AI** (AI as the asset): a sync function in the claims VPC copies archive documents over the hybrid link into S3; the Knowledge Base cites them. Needs Bedrock quota (see section 10).

**B · The failover timeline** (AI as the teammate): `scripts/failover_timeline.py` merges the VPN tunnel logs with the reader's per-second results. **Code** builds the ordered timeline, including when tunnel 1 went down, the first failed read, the first good read on tunnel 2, and the measured gap. Each line cites its log entry. The model only writes it up in plain language.

## 7. The stress test: kill tunnel 1 at 22:00

1. Both tunnels are UP; tunnel 1 carries the traffic (shorter AS path).
2. The reader calls the archive once a second and logs every result.
3. All traffic to and from tunnel 1's AWS endpoint is dropped on the router (the line goes dead; nothing says goodbye).
4. AWS's dead-peer detection notices, BGP on tunnel 1 times out, AWS withdraws that route, and traffic moves to tunnel 2.
5. The timeline shows the gap between the last good read on tunnel 1 and the first good read on tunnel 2.

## 7b. What the test showed (2026-12-14, us-east-1)

| Exhibit | Result |
|---|---|
| A | Direct Connect gateway associated with the transit gateway, allowed prefix 10.40.0.0/16 (no transit VIF: it needs a circuit) |
| B | Both tunnels UP, 1 BGP route each; on the router both IKEv2 SAs ESTABLISHED |
| C | Transit gateway route 172.16.0.0/16 → VPN attachment; tunnel 2 carries the 65010 ×3 prepend |
| D | From AWS, `archive.halcyon.internal` → 172.16.1.10 and CLM-1001 read in 8 ms; from the data centre, `claims-api.aws.halcyon.internal` → 10.40.10.100 |
| E | The Resolver query log has the archive lookup |
| F | The dev VPC resolves both names through the Profile alone; the Profile is in the RAM share |
| G | 3 archive documents copied over the link into S3. Knowledge Base ingestion answered 429 (account quota) |
| H | Tunnel 1 cut at 23:58:00.6. Last good read 23:57:59.9, first good read on tunnel 2 23:58:45.9: **46.1 s gap**, 45 of 150 reads failed. AWS's tunnel log: DPD request at +5 s, 3 retransmits 10 s apart, "DPD timed out" at 23:58:46.1. Telemetry showed tunnel 1 DOWN at 23:58:53 |
| I | The code-built timeline (H), every line citing its log entry. The model's wording is not shown: Bedrock answered "Too many tokens per day" (test account quota 0) |

**What it means.** Recovery landed within a fraction of a second of AWS's dead-peer timeout, not at the 30-second BGP hold timer, so in this test the AWS side's DPD set the pace. For faster VPN failover, tune the tunnels' DPD timeout and BGP timers; for the primary path, Direct Connect with BFD detects a dead link in about a second. After the line was restored, the router re-established tunnel 1 within about 40 s (IKE_SA_INIT, IKE_AUTH, both SAs).

## 8. Build phases and their exhibits

| Phase | Build | Deliverable | Exhibit |
|---|---|---|---|
| 1 · The VPN path | simulated data centre, VPN with two BGP tunnels, transit gateway, claims VPC, reader | the archive reachable from AWS | **B** both tunnels UP, routes accepted · **C** the preferred path |
| 2 · Direct Connect | Direct Connect gateway + transit gateway association; transit VIF settings documented | the primary path ready for the circuit | **A** configuration |
| 3 · Hybrid DNS | outbound + inbound endpoints, forwarding rule, private zone, query logging | names resolve on both sides | **D** archive name resolves · **E** query log line |
| 4 · One DNS setup | Route 53 Profile, RAM share | one bundle for every VPC | **F** Profile associated and shared |
| 5 · Tonight's test | kill tunnel 1, tunnel logs, timeline | a measured failover | **H** timeline + gap · **I** the model's write-up |
| 6 · The archive in the AI | archive sync, S3, Knowledge Base | answers citing the archive | **G** cited answer |

The verdict rests on **H, D and C** (said as exhibits one, two, three).

## 9. What the lab contains

```text
labs/aws-security-labs/aws-trk1-network-security/AWS-TRK1.03-hybrid-failover/
├── README.md, console-guide.md, COST.md
├── architecture/        # diagram, ADR-001 (DX + VPN vs two DX), threat notes, this report
├── terraform/           # data-centre VPC + router, VPN, transit gateway, claims VPC, Resolver, Profile, DX gateway
├── app/                 # reader, archive sync
└── scripts/             # verify.sh, failover.sh, failover_timeline.py, teardown.sh
```

**Cost gates:** `enable_dx_resources` (Direct Connect gateway association: a transit gateway attachment-hour), `enable_profile` (about $0.75 an hour), `enable_archive_kb` (Bedrock). Resolver endpoints are the biggest hourly line (4 IPs ≈ $0.50 an hour). Check the rates before quoting, and tear it down the same day.

## 10. Still to decide or check
- The test account's Bedrock quota is 0, so the Knowledge Base answer (G) and the model's write-up (I) weren't captured. Re-run `scripts/verify.sh` and `scripts/failover.sh` once AWS Support raises it.
- A transit VIF can't be created without a physical connection, so exhibit A is configuration and is labelled that way on screen.
- Confirm the Route 53 Profile price in USD for us-east-1.

## Sources
- [Direct Connect Resiliency Toolkit](https://docs.aws.amazon.com/directconnect/latest/UserGuide/resiliency_toolkit.html)
- [Configure Direct Connect and VPN failover with Transit Gateway (re:Post)](https://repost.aws/knowledge-center/dx-configure-dx-and-vpn-failover-tgw) · [How Transit Gateway works](https://docs.aws.amazon.com/vpc/latest/tgw/how-transit-gateways-work.html)
- [Asymmetric routing with a VPN backup](https://aws.amazon.com/premiumsupport/knowledge-center/direct-connect-asymmetric-routing)
- Pricing (check before quoting): [Route 53](https://aws.amazon.com/route53/pricing/) · [Direct Connect](https://aws.amazon.com/directconnect/pricing/) · [Site-to-Site VPN](https://aws.amazon.com/vpn/pricing/)
