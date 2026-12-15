# AWS-TRK1.01 · Securing an AWS Bedrock AI Workload Without Public Internet

**Solution report** · status: **closed 2026-12-15** · lab tested 2026-12-13 (us-east-1: default, break-it and BEFORE modes), torn down · every exhibit is real output in `evidence/`; the model's answers aren't shown because the test account's Bedrock quota was 0 (the private path to Bedrock is proven) · options J and K are lab options, not run for the video

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | Legal (the General Counsel). Inner shape: cross-examination, one question per service |
| **The problem** | a new AI claims assistant reads claim files and answers adjusters' questions, but Halcyon's network sends everything out through a NAT gateway |
| **What must stay true** | not one packet touches the public internet; the assistant can reach nothing but approved AWS services; Halcyon can prove both |
| **Track and tags** | Track 1 · Block A · The Network |

---

## 1. The business scenario

Halcyon's claims team wants an assistant that answers questions like "what does the hail SOP say about roof photos?" from its own documents, with citations. The documents include policy details and fraud indicators, so Legal sets one requirement before anything ships:

> Not one packet may touch the public internet, and the assistant must not be able to reach anything but approved AWS services.

The old network can't meet it. Every subnet routes to a NAT gateway, so any workload can reach any address on the internet, and nothing on that path checks *what* is being called.

## 2. Legal's questions, step by step

1. **Where does the assistant live?** In the app tier of a VPC whose range comes from the **IPAM** plan. The route table has only local routes.
2. **Can it reach Bedrock?** Through an **interface endpoint** (PrivateLink). Private DNS makes the Bedrock name resolve to a private IP in the endpoint tier.
3. **What can it talk to?** Its **security group** allows 443 to the endpoint security group and to the S3 prefix list, and nothing else. The **NACL** is the stateless backstop on the subnet.
4. **What can pass through the door?** The **endpoint policy**: this Knowledge Base and the approved model, for this account only.
5. **Does it answer from Halcyon's documents?** The **Bedrock Knowledge Base** retrieves passages from an **S3 Vectors** index and the approved model writes a cited answer.
6. **Could stolen keys read the documents?** The **S3 gateway endpoint** allows only the claims bucket, and the bucket policy denies the assistant's role unless the request comes through that endpoint.
7. **Finance objects: why not a NAT gateway?** It works, but every packet has a way out and no policy on the path. The cost comparison is below.
8. **The stress test:** remove the Knowledge Base door. The assistant goes dark instead of finding another way out.
9. **Prove it.** **Reachability Analyzer** finds the path to the endpoint and no path to the internet; **Flow Logs** record where traffic actually went; the AI teammate turns the records into a verdict.

## 3. Architecture

```mermaid
flowchart LR
  net(("Internet"))
  subgraph region["Region us-east-1"]
    subgraph vpc["Claims VPC · 10.40.0.0/16 + IPv6 · no IGW · no NAT"]
      subgraph app["App tier (private)"]
        l["① Claims assistant (Lambda)"]
        p["Probe ENI"]
      end
      subgraph ept["Endpoint tier (private)"]
        e1["② Interface endpoint<br/>bedrock-agent-runtime"]
        e2["Interface endpoint<br/>bedrock-runtime"]
      end
      gw["⑤ S3 gateway endpoint"]
      fl["⑧ VPC Flow Logs"]
      ipam["VPC IPAM"]
    end
    kb["③ Bedrock Knowledge Base"]
    sv[("S3 Vectors")]
    fm["④ Approved model<br/>nova-lite, in-Region"]
    docs[("⑥ S3 claim documents")]
    ra["⑦ Reachability Analyzer"]
    ai["⑨ AI teammate<br/>explain_flows.py"]
  end
  l -- "443 · private DNS" --> e1 --> kb --> sv
  kb --> fm
  l --> e2 --> fm
  l -- "prefix-list route" --> gw --> docs
  kb -. "ingestion (service side)" .-> docs
  l -. "✗ no route · no SG rule" .-x net
  fl --> ai
```

**Read it as one rule with three proofs.** The rule is that there is no path out: no internet gateway, no NAT, no default route, no security-group rule. The three proofs are the private DNS answer, Reachability Analyzer, and the flow verdict.

The interactive version ([open it in your browser](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.01-bedrock-private-access/architecture/solution-report.html)) draws the same architecture with the official AWS icons. It lets you show the private path, the old NAT path, the proof path or the partner option, each build phase, or play Legal's questions exhibit by exhibit, with the real lab result on every service.

## 4. Every service and its job

| Service | Its job at Halcyon | What it stops | The one setting |
|---|---|---|---|
| **Amazon VPC** (taught): subnets, route tables, security groups, NACLs, IPv6 | a private network in two tiers with no route out | any path to the internet | app route table: local routes only |
| **VPC IPAM** (taught) | the VPC's range comes from the address plan | overlaps found the day two networks meet | Advanced tier (the free tier can't create a pool in the private scope) |
| **Interface endpoints / PrivateLink** (taught) | private paths to Bedrock | calls to other models, Knowledge Bases or accounts | endpoint policy; private DNS on |
| **S3 gateway endpoint** (taught) | private S3 access, as a route | reaching any bucket but the claims bucket | endpoint policy: claims bucket only |
| **VPC Block Public Access** (taught, option) | a Region-wide guard against opening a door later | an internet gateway added by mistake | bidirectional mode (affects every VPC in the Region) |
| **Reachability Analyzer** (taught) | proves one path exists and the other doesn't | arguing about whether there's a way out | two paths: to the endpoint, to 1.1.1.1:443 |
| **VPC Flow Logs** (taught) | a record of where traffic actually went | a verdict nobody can check | custom format with `flow-direction` and `traffic-path` |
| **Traffic Mirroring** (taught, option) | a packet copy for inspection | — | VXLAN (UDP 4789) to a sensor; shows metadata, not TLS content |
| **Amazon Bedrock** (AI) | writes the answer | — | in-Region model ID (no `us.` prefix) |
| **Bedrock Knowledge Bases** (AI) | retrieval over the claim documents, with citations | — | Titan Text Embeddings V2, 1,024 dimensions |
| **Amazon S3 Vectors** (taught) | the vector store behind the Knowledge Base | — | cosine distance |
| S3, Lambda, IAM, CloudWatch Logs (reused) | documents, the assistant, roles, flow records | stolen keys reading the bucket (bucket policy) | `aws:SourceVpce` condition |

## 5. Design rules (what people get wrong)

1. **Private DNS needs DNS support and DNS hostnames on the VPC.** Without them the Bedrock name resolves to public IPs, and the call has nowhere to go.
2. **An endpoint policy limits what passes through the door, not who can open it.** Keep the security groups as well.
3. **A gateway endpoint is a route, not an interface.** It has no hourly or data charge, and it only works for the route tables it's attached to.
4. **The Knowledge Base reads S3 with its own role.** That's why the bucket policy restricts the *assistant's* role, not every principal.
5. **A `us.` model ID is a cross-Region inference profile.** The network stays private, but prompts may be processed in other US Regions. Residency is a separate decision, not a network one.
6. **The blocked attempts left no REJECT records** in four hours of testing. That's our observation from this lab, not a general AWS rule: don't build a detection on it.
7. **Cost doesn't decide this one, the requirement does.** At two services, endpoints already cost less than two NAT gateways (about $29.20 vs $65.70 a month before data, check before quoting). Endpoints stay cheaper up to about 4 services at 1 GB a month, or 6 at 1 TB.
8. **A private network doesn't stop prompt injection.** That's AWS-TRK1.07.

## 6. The AI features

**A · A private RAG assistant** (AI as the asset)
- Claim documents in S3 → Knowledge Base → S3 Vectors index; the approved model writes the answer and cites the document.
- Every call goes through an endpoint with a policy; there's no internet path to fall back on.
- **Not shown:** a cited answer. The calls reached Bedrock through the private endpoint and were throttled by the test account's quota (0), not denied by the network. That proves the path, not the answer. In an account with quota, `verify.sh` step 5 prints the answer and its source.

**B · "Where did the traffic go?"** (AI as the teammate)
- `scripts/explain_flows.py` lists every destination in the flow records.
- Code, not the model, sorts each one into *inside the VPC*, *S3 through the gateway endpoint* or ***outside***, and sets the verdict. Then the model explains it in plain language.
- Lab result: private design **HOLDING**; the NAT window shows **8 OUTSIDE** destinations, all first seen 20:26–20:28. The model's plain-language explanation isn't shown (same quota); the verdict comes from code either way.

## 7. The stress test: remove the Knowledge Base door

1. Apply with `break_remove_agent_endpoint=true`: the `bedrock-agent-runtime` endpoint is gone.
2. The Bedrock name now resolves to public IPs (for example 18.214.210.204).
3. The call fails with `ConnectTimeoutError`: there's no route and no security-group rule to the internet.
4. In the old design the same call would have gone out through the NAT. Here the assistant goes dark instead of quietly finding another path.

## 8. Build phases and their exhibits

| Phase | Build | Deliverable | Exhibit · real result |
|---|---|---|---|
| 1 · The private network | IPAM pool, dual-stack VPC, app and endpoint tiers in two AZs | a VPC with nowhere to go | **A** local routes only |
| 2 · Private doors | two Bedrock interface endpoints with policies, the S3 gateway endpoint | private paths to exactly two services | **B** name → 10.40.10.16 · **C** egress 443 to endpoints and S3 only, internet BLOCKED · **D** strict endpoint policy |
| 3 · The assistant | documents, Knowledge Base, S3 Vectors, model, Lambda, bucket policy | a private RAG assistant | **E** the call reaches Bedrock privately: 429 (quota 0), answer not shown · **F** bucket policy on `aws:SourceVpce` |
| 4 · Proof | Reachability Analyzer, custom Flow Logs, `explain_flows.py` | evidence a lawyer can read | **H** endpoint: found; 1.1.1.1:443: not found, `ENI_SG_RULES_MISMATCH` · **I** HOLDING; NAT window 8 OUTSIDE |
| 5 · Before, after, break-it | `legacy_open_egress`, `break_remove_agent_endpoint` | the old way out shown; the new design failing safe | **G** public IPs + `ConnectTimeoutError` |
| 6 · Options | Block Public Access, Traffic Mirroring, partner PrivateLink (broker VPC with the same range) | a Region-wide guard, a packet view, a partner door | **J**, **K**: lab options (switch and settings shown, not run for the video) |

The verdict rests on **B, H and I** (said as exhibits one, two, three).

## 9. The lab

`labs/aws-security-labs/aws-trk1-network-security/AWS-TRK1.01-bedrock-private-access/`: Terraform, `scripts/verify.sh`, `scripts/explain_flows.py`, `scripts/teardown.sh`, the claims assistant (`app/`), four sample claim documents, a console guide, `COST.md` and the architecture pack (diagram, ADR-001 NAT vs endpoints, threat notes).

| Check | AFTER | BROKEN | BEFORE |
|---|---|---|---|
| Bedrock name resolves privately | 10.40.x | public IPs | public IPs |
| Internet from the app tier | BLOCKED | BLOCKED | REACHABLE |
| S3 through the gateway endpoint | 4 documents | 4 | 4 |
| Reachability: app → internet | not found | not found | found |
| `ask` | reached Bedrock through the endpoint (throttled) | `ConnectTimeoutError` | reached the public endpoint through NAT (throttled) |

Teardown removed all 62 resources in about 23 minutes (mostly waiting for Lambda's network interfaces).

**Cost gates:** `legacy_open_egress` (two NAT gateways), `enable_partner_privatelink` (NLB, ALB, a second VPC), `enable_traffic_mirroring` (two EC2 instances), `enable_vpc_block_public_access` (Region-wide, free but affects every VPC), `enable_bedrock_invocation_logging` (Region-wide; logs contain prompt text). The default build is about $1 a day. Check the rates before quoting.

## 10. Still to decide or check
- Closed without Bedrock quota (decision 2026-12-15). Viewers with quota get the answer from the same scripts; nothing in the episode depends on it.
- Deploy and capture the options (J, K) if the episode keeps those scenes; otherwise cut them.
- The opening line "everything ran in a real AWS account" is only true once E is captured.
- Re-check the NAT and PrivateLink prices for us-east-1 (the NAT rate on the pricing page was a US East (Ohio) example).

## Sources
- [AWS PrivateLink and interface VPC endpoints](https://docs.aws.amazon.com/vpc/latest/privatelink/create-interface-endpoint.html)
- [Gateway endpoints for Amazon S3](https://docs.aws.amazon.com/vpc/latest/privatelink/vpc-endpoints-s3.html)
- [VPC Block Public Access](https://docs.aws.amazon.com/vpc/latest/userguide/security-vpc-bpa.html)
- [Reachability Analyzer](https://docs.aws.amazon.com/vpc/latest/reachability/what-is-reachability-analyzer.html)
- [Bedrock cross-Region inference](https://docs.aws.amazon.com/bedrock/latest/userguide/cross-region-inference.html)
- Pricing (check before quoting): [Amazon VPC pricing](https://aws.amazon.com/vpc/pricing/) · [AWS PrivateLink pricing](https://aws.amazon.com/privatelink/pricing/)
