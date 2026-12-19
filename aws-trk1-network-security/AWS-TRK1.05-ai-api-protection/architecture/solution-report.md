# AWS-TRK1.05 · Protecting an AWS AI API from Bot Abuse and Data Exfiltration: WAF, Network Firewall and DNS Firewall

**Solution report** · status: built and tested on 2026-12-14 · Door 1 8 of 8 · Door 2 6 of 6 · exhibits A–K captured · closed 2026-12-15 (model write-ups not shown: test account Bedrock quota 0)

| | |
|---|---|
| **Company** | ObttivityAI, a hosted AI inference platform for developers (fictional, outside the Halcyon world) |
| **Who asks (The Hearing)** | the CFO. Inner shape: an escape room with two doors to close |
| **The problem** | bots flood the public inference API and burn the token bill (denial of wallet), while a compromised data-science notebook tries to send model data out |
| **What must stay true** | paying customers keep their service; data scientists keep using Bedrock; spend has a ceiling; the notebook reaches nothing it isn't allowed to; someone can explain what happened |
| **Track and tags** | Track 1 · Block B · Perimeter, Identity, Keys |

---

## 1. The business scenario

ObttivityAI sells API access to hosted models: customers call `POST /inference` with an API key and pay per token. Its costs are tokens too, so every request that reaches the model costs ObttivityAI money, whoever sent it.

One morning the CFO sees two things at once:
1. **Door 1, denial of wallet.** Inference spend is climbing far faster than revenue. Scripts are calling the API as fast as they can, rotating user agents, and some are probing it with injection strings.
2. **Door 2, exfiltration.** Security telemetry shows a data-science notebook trying to reach hosts nobody approved, with model files in the request.

The CFO wants both doors closed, without switching off paying customers or the research team's Bedrock work, and wants evidence.

## 2. The escape room, step by step

1. **Door 1 is open.** Bots hit `/inference`; every call that reaches the model costs tokens.
2. **The edge.** **Shield Standard** already protects CloudFront against network floods, for free. **Shield Advanced** is a $3,000-a-month, one-year decision, not a default.
3. **The filter.** A **WAF web ACL** on **CloudFront**: rate-based rules per IP *and per API key*, **Bot Control** (common level) to label scripted clients, and managed rules for injection probes. A paying customer's key keeps working.
4. **No side door.** CloudFront adds a secret origin header; the API's own URL refuses anything without it, so bots can't skip the edge.
5. **A ceiling on spend.** The inference function publishes its estimated token cost; a CloudWatch alarm trips a **circuit breaker** that cuts the API's usage-plan throttle to a floor (never zero) and alerts finance and security.
6. **The AI teammate.** WAF logs flow through **Firehose** to S3; code groups thousands of records into a few candidate campaigns, and the model writes the report, citing record IDs. A person decides what to block.
7. **Door 2 is open.** The notebook's VPC has **no internet gateway**; its default route goes to the **transit gateway**, and from there to an inspection VPC.
8. **The allow-list.** **Network Firewall** allows TLS only to approved names, Bedrock included, and default-drops everything else.
9. **Blocked and logged.** An upload to an unapproved host and a raw-IP connection are dropped; **DNS Firewall** answers the exfil domain with NXDOMAIN.
10. **Prove it.** **Network Access Analyzer** finds no path from the notebook to an internet gateway that skips the firewall. Add a bypass and it finds one.
11. **Everywhere.** **Network Security Manager** applies the WAF policy across accounts; **Firewall Manager** does the same for Network Firewall and DNS Firewall.

## 3. Architecture

```mermaid
flowchart LR
  users([Paying customers]) --> cf
  bots([Bots]) --> cf
  subgraph edge["Edge (global)"]
    shield["Shield Standard"]
    cf["② CloudFront"]
    waf["③ WAF web ACL<br/>rate limits · Bot Control · managed rules"]
  end
  subgraph region["Region us-east-1"]
    subgraph door1["Door 1 · the inference API"]
      api["④ API Gateway<br/>origin check + usage plan"]
      inf["Inference (Lambda)"]
      model["Amazon Bedrock"]
      alarm["⑤ Spend alarm"]
      brk["Circuit breaker"]
    end
    subgraph secops["Security operations"]
      fh["Firehose aws-waf-logs-"]
      s3[("Log archive (S3)")]
      ai["⑥ AI teammate: campaign report"]
      nsm["Network Security Manager"]
      fms["Firewall Manager (gated)"]
      naa["⑩ Network Access Analyzer"]
    end
    subgraph research["Research VPC · no IGW"]
      nb["⑦ Notebook host"]
      dnsfw["⑨ DNS Firewall"]
    end
    tgw{{"Transit Gateway"}}
    subgraph insp["Inspection VPC"]
      nfw["⑧ Network Firewall<br/>allow-list (SNI)"]
      nat["NAT gateway"]
      igw["Internet gateway"]
    end
    bed["Bedrock endpoint (allowed)"]
    subgraph partner["Partner appliance path (option)"]
      gwlbe["GWLB endpoint"] --> gwlb["Gateway Load Balancer"] --> appl["Appliance"]
    end
  end
  shield -.-> cf
  waf -.-> cf
  cf -- "origin header" --> api --> inf --> model
  inf --> alarm --> brk -. "cut throttle" .-> api
  waf --> fh --> s3 --> ai
  nsm -. "central WAF policy" .-> waf
  nb --> tgw --> nfw --> nat --> igw --> bed
  nfw -. "✗ dropped" .-x net([Unapproved hosts])
  nb --> dnsfw
```

**Read it as two doors with one rule each.** Door 1: nothing reaches the model unless it came through the edge, within its limits. Door 2: nothing leaves the notebook unless it passes the firewall's allow-list.

The interactive version ([open it in your browser](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.05-ai-api-protection/architecture/solution-report.html)) draws the same architecture with the official AWS icons. It lets you show each door, each build phase, or play the escape room step by step.

## 4. Every service and its job

| Service | Its job at ObttivityAI | What it stops | The one setting |
|---|---|---|---|
| **AWS Shield** (taught) | Standard: network floods on CloudFront, free. Advanced: response team, cost protection, L7 auto-mitigation | SYN floods, reflection attacks | Advanced is $3,000/month with a one-year commitment: never enabled in the lab |
| **AWS WAF** (taught) | filters every request before it costs tokens | floods, scripted clients, injection probes | rate-based rule keyed on the API key header |
| **AWS Network Security Manager** (taught) | one WAF (and Shield Advanced) policy applied across accounts | an API shipping without the web ACL | hourly per account per Region + per protected resource (check before quoting) |
| **AWS Network Firewall** (taught) | stateful egress inspection for the notebook | uploads to unapproved hosts, raw-IP connections | strict order, default drop, allow-list on TLS SNI / HTTP host |
| **Gateway Load Balancer** (taught, option) | transparent steering to third-party appliances over GENEVE | appliances that can't scale or fail over | GENEVE target group |
| **AWS Firewall Manager** (taught, walkthrough) | Organization-wide Network Firewall, DNS Firewall and security-group policies | a new VPC with no firewall | needs Organizations + AWS Config; $100 per policy per Region per month (check before quoting) |
| **Route 53 Resolver DNS Firewall** (taught) | answers only approved domains for the notebook VPC | data leaving in DNS queries | allow-list, then block `*` with NXDOMAIN |
| **VPC Network Access Analyzer** (taught) | proves nothing bypasses the firewall | a forgotten route around inspection | scope: notebook ENIs → internet gateways, excluding the firewall |
| CloudFront, API Gateway, Lambda, Transit Gateway, Firehose, S3, EC2, SNS (reused) | edge, API, inference and breaker, egress hub, logs, notebook host | — | — |
| **Amazon Bedrock** (AI) | the model behind the API; the notebook's approved service; writes the campaign report | — | — |

## 5. Design rules (what people get wrong)

1. **WAF on CloudFront is useless if the API's own URL is public.** The origin must refuse anything without CloudFront's secret header.
2. **Rate-limit per API key, not only per IP.** Bots rotate IPs; one leaked key is still one key.
3. **WAF rate-based rules aren't DDoS protection, and Shield isn't request filtering.** Shield Standard handles network floods; WAF handles requests.
4. **A blocked request costs almost nothing; an answered one costs tokens.** Put every filter before the model, and a spend breaker after it.
5. **An SNI allow-list trusts the name the client sends.** Default-drop connections with no name, and consider TLS inspection (extra cost) for high-risk egress.
6. **DNS Firewall alone doesn't stop exfiltration.** A raw-IP connection never asks DNS, which is why Network Firewall default-drops too.
7. **Network Access Analyzer proves configuration; it doesn't block anything.** Run it after every network change.
8. **Gateway Load Balancer isn't a front end for Network Firewall.** It's a different inspection model, for third-party appliances.
9. **Network Security Manager and Firewall Manager split the work.** AWS's pages describe Network Security Manager as covering WAF and Shield Advanced policies; Firewall Manager also covers Network Firewall, DNS Firewall and security groups. (The outside report this episode started from called Network Security Manager Firewall Manager's successor and US-East-only; AWS's pages say neither, so the episode doesn't either.)
10. **Never let the AI's report block anything by itself.** It proposes, citing record IDs; a person checks the logs and decides.

## 6. The AI features

**A · The inference API is the target** (AI as the asset). Every control in Door 1 exists because answering a request costs tokens. The lab's inference function estimates the token cost of each call and publishes it, so the alarm and the breaker work even when the model is throttled.

**B · Bot campaigns from WAF logs** (AI as the teammate)
- Firehose delivers every WAF record to S3.
- `campaigns()` in `scripts/lab.py` (code; `scripts/verify.sh campaigns`) groups records by shared features: client IP, user agent, path, the rules that matched, the labels Bot Control added, request rate, and time window. Each candidate campaign keeps the IDs of its records.
- The model writes the report as JSON: classification, evidence, affected paths, confidence, and a recommended mitigation. It must cite record IDs and say what it doesn't know.
- Nothing is blocked automatically.

## 7. The stress test: both doors at once

The bot script and the exfiltration attempt run together:
- bots over the limit get 429s or blocks, by rule, while a paying customer's key keeps getting answers;
- a direct call to the API URL is refused;
- the notebook reaches Bedrock, while the upload, the raw-IP connection and the exfil lookup fail and are logged;
- the spend alarm's graph flattens.

## 7b. What the test showed (2026-12-14, us-east-1)

| Exhibit | Result |
|---|---|
| A | 11,218 bot requests in 90 s; 11,153 blocked at the edge. The stolen-key flood got 65 answers before the per-IP rate limit caught up, then 5,010 blocks; every scraper and probe request blocked |
| B | The paying customer, calling from AWS during the flood: 33 of 33 answered |
| C | Through CloudFront: 200. Straight to the execute-api URL with the same key: 403 |
| D | A leaked key at 1 call a second with long prompts and an SDK user agent: 50 of 50 passed the edge. The spend alarm went to ALARM; the breaker cut the API to 1 request a second (burst 2); the customer still got 3 of 3 answers |
| E | 24,067 WAF records → 10 candidate campaigns, each with request IDs (client IPs masked). Model write-up not shown (quota 0) |
| F | The notebook reached Bedrock through the firewall (Bedrock answered with the account's quota error) |
| G | Unapproved host and raw-IP TLS both dropped; 20 alert lines |
| H | Exfil domain → NXDOMAIN; the query log shows BLOCK |
| I | No path from the notebook to an internet gateway that skips the firewall; with the bypass added, 2 findings |
| J | AI draft from one sentence (it pointed at a placeholder rule group ARN: a human must fix it). Then rule → template → policy (remediation off) → scope → deployment ACTIVE; coverage IN_EFFECT; the distribution's own web ACL untouched |
| K | The stand-in appliance logged the notebook's flow inside GENEVE |

**Four things the test taught, now in the lab:**
1. **HOME_NET.** Network Firewall's domain lists only inspect traffic *from* HOME_NET, which defaults to the firewall's own VPC. With central inspection the spokes are elsewhere, so nothing matched and the default drop caught everything, Systems Manager included.
2. **Log delivery.** The firewall logged nothing until a CloudWatch Logs resource policy for the log-delivery service existed.
3. **The threshold sits between normal and abuse.** Too low, and the paying customer's own traffic trips the breaker.
4. **The edge can't see a careful leaked key.** At one call a second with a real SDK's user agent, it looks like a customer. That's what the spend breaker is for.

## 8. Build phases and their exhibits

| Phase | Build | Deliverable | Exhibit |
|---|---|---|---|
| 1 · The API and its edge | CloudFront, Shield Standard, API Gateway (API keys, origin check), inference function | reachable only through the edge | **C** direct URL refused |
| 2 · Close Door 1 | WAF: managed rules, Bot Control, rate limits per IP and per key; spend alarm + breaker | bots stopped, customers served, spend capped | **A** bot run by rule · **B** valid key works · **D** breaker trips |
| 3 · Logs and the AI | WAF → Firehose → S3; clustering; the model's report | campaigns, not single requests | **E** campaign report |
| 4 · Close Door 2 | research VPC (no IGW), transit gateway, inspection VPC with Network Firewall + NAT, DNS Firewall | Bedrock only | **F** Bedrock allowed · **G** host + raw IP dropped · **H** exfil NXDOMAIN |
| 5 · Prove it | Network Access Analyzer; `break_bypass` | no way around the firewall | **I** no findings, then the bypass found |
| 6 · Central policy, options | Network Security Manager; Firewall Manager walkthrough; GWLB appliance | the same controls everywhere | **J** central policy · **K** appliance sees GENEVE flows |

The verdict rests on **A, G and I** (said as exhibits one, two, three).

## 9. What the lab contains

```text
labs/aws-security-labs/aws-trk1-network-security/AWS-TRK1.05-ai-api-protection/
├── README.md, console-guide.md, COST.md
├── architecture/        # diagram, ADR-001 (Network Firewall vs GWLB appliance; Shield Advanced in dollars), threat notes, this report
├── terraform/           # edge + WAF, API + breaker, logging, research + inspection VPCs, DNS Firewall, NAA, GWLB option
├── app/                 # inference, breaker, customer, appliance.sh (GWLB option)
└── scripts/             # verify.sh, lab.py (door1 bots, campaigns, door2 exfil, naa, gwlb), nsm.py, teardown.sh
```

**Cost gates:** `enable_gwlb_appliance`, `enable_firewall_manager` (monthly policy fee, so walkthrough only), `break_bypass`; Shield Advanced is never enabled. The main hourly lines are the Network Firewall endpoint (about $0.395 an hour), transit gateway attachments and the NAT gateway. WAF's web ACL, rule and Bot Control fees are prorated hourly. Check the rates before quoting, and tear it down the same day.

## 10. Still to decide or check
- Closed without Bedrock quota (decision 2026-12-15): the notebook's Bedrock call proves the *path* (it reaches the endpoint and is throttled), and the campaign table is real. The model's write-up isn't shown; with quota, the same script writes it.
- Network Security Manager works from the API (boto3 `network-security-manager`): tested end to end on 2026-12-14. There's no Terraform resource yet, so the lab drives it from `scripts/nsm.py`. In a standalone account, scopes can't use `accountFilter` (that's for Organizations).
- Company name: **ObttivityAI** (fictional, chosen 2026-12-14, replacing an earlier name that was too close to Microsoft Sentinel). Settle the on-camera pronunciation before recording, and spell it the same way on every card. The lab evidence from the 2026-12-14 test still shows the old resource prefix.

## Sources
- [AWS Network Security Manager](https://aws.amazon.com/network-security-manager/) · [FAQ](https://aws.amazon.com/network-security-manager/faqs/) · [pricing](https://aws.amazon.com/network-security-manager/pricing/)
- [Firewall Manager pricing](https://aws.amazon.com/firewall-manager/pricing/) · [Network Firewall pricing](https://aws.amazon.com/network-firewall/pricing/) · [Feb 2026 Network Firewall price changes](https://aws.amazon.com/about-aws/whats-new/2026/02/aws-network-firewall-new-price-reduction)
- [AWS WAF pricing](https://aws.amazon.com/waf/pricing/) (changes on 1 February 2027) · [Shield pricing](https://aws.amazon.com/shield/pricing/)
- [Route 53 pricing (DNS Firewall)](https://aws.amazon.com/route53/pricing/) · [Elastic Load Balancing pricing (GWLB)](https://aws.amazon.com/elasticloadbalancing/pricing/) · [VPC pricing (Network Access Analyzer)](https://aws.amazon.com/vpc/pricing/)
