# AWS-TRK1.04 · Scaling an AWS AI App for a 40x Traffic Surge: Route 53, CloudFront and Global Accelerator

**Solution report** · status: built and tested on 2026-12-14 · verify 8 of 8 · Region failover: Route 53 ≈50 s, Global Accelerator ≈60 s · the surge hit the account's Lambda concurrency limit

| | |
|---|---|
| **Company** | HailWatch, an insurtech that runs hail-damage assessment for several insurers (fictional) |
| **Who asks (The Hearing)** | the Chief Operating Officer, over one storm shift |
| **The problem** | a hailstorm sends 40x the normal traffic in two hours: photo uploads, AI assessments and status checks, from several countries |
| **What must stay true** | the app stays reachable if a Region fails; each insurer gets only the AI tokens it pays for; when it gets slow, the team can tell whether the problem is inside HailWatch or on the internet |
| **Track and tags** | Track 1 · Block A · The Network · `N A G` |

---

## 1. The business scenario

HailWatch serves three kinds of user:
- **Insurers** call its API to submit and analyse claims. Each insurer has a monthly token allowance for AI assessments.
- **Adjusters** (the people who inspect damage for the insurer) upload roof and vehicle photos.
- **Customers** check the progress of their claim.

On a storm day, thousands of them arrive at once. Three things go wrong:
1. **The surge.** Traffic jumps without warning, mostly photo uploads and AI requests.
2. **A Regional failure.** One Region's application endpoint becomes unhealthy in the middle of the storm.
3. **"It's slow."** Customers complain, and nobody can say whether the cause is HailWatch's own code or the internet between the customer and AWS.

## 2. One customer's journey

1. The customer opens `app.hailwatch.example`. **Route 53** answers with a healthy endpoint, and **DNSSEC** proves the answer wasn't forged.
2. **CloudFront** serves the web app from an edge location near them.
3. They upload hail photos to **S3** through a pre-signed URL. The upload doesn't pass through the API.
4. The S3 event starts a **Lambda** function, which sends the photo to **Rekognition** for triage.
5. They ask for an AI assessment through **API Gateway** (`POST /v1/claims/analyze`).
6. Lambda checks the insurer's token balance in **DynamoDB**, reserves tokens, and calls the model through **Amazon Bedrock**.
7. The answer **streams** back token by token. API Gateway REST APIs support response streaming.
8. Meanwhile, insurers' claims systems connect through **Global Accelerator** to an **NLB** (TCP) or **ALB** (HTTPS) in the nearest healthy Region.
9. **Internet Monitor** watches the internet path to customers. **Network Synthetic Monitor** watches the path to the partner insurers' systems. An **AI summary** says which side the slowdown is on.

## 3. Architecture

```mermaid
flowchart LR
  users([Customers, adjusters,<br/>insurers' systems])
  subgraph global["Global (edge)"]
    r53["① Route 53<br/>latency + failover routing<br/>health checks · DNSSEC"]
    cf["② CloudFront<br/>web app + cached content"]
    ga["⑧ Global Accelerator<br/>two static anycast IPs"]
    acm["ACM<br/>TLS certificates"]
  end
  subgraph regA["Region A · us-east-1"]
    apiA["⑤ API Gateway<br/>streaming REST API"]
    lA["⑥ Lambda<br/>quota + orchestration"]
    albA["ALB (HTTPS)"]
    nlbA["NLB (TCP)"]
    s3A["③ S3 photos"]
    rekA["④ Rekognition"]
  end
  subgraph regB["Region B · us-west-2"]
    apiB["API Gateway"]
    lB["Lambda"]
    albB["ALB"]
    nlbB["NLB"]
  end
  ddb[("DynamoDB global table<br/>token ledger")]
  br["⑦ Amazon Bedrock<br/>streamed answers"]
  subgraph obs["⑨ Observability"]
    im["Internet Monitor"]
    nsm["Network Synthetic Monitor"]
    cw["CloudWatch"]
    ai["AI incident summary"]
  end
  users --> r53
  users --> cf
  r53 --> apiA & apiB
  cf --> s3A
  users --> ga --> albA & nlbA & albB & nlbB
  apiA --> lA --> ddb
  apiB --> lB --> ddb
  lA --> br
  lB --> br
  s3A --> rekA
  acm -.-> cf & apiA & albA
  im & nsm & cw --> ai
```

**Read it as three separate paths, not one chain:**
- **DNS path:** Route 53 picks the healthy Region for the API name.
- **Web path:** CloudFront delivers the web app and the cached content.
- **Partner path:** Global Accelerator sends insurers' system-to-system traffic to an ALB or NLB.

The interactive version ([solution-report.html](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.04-global-traffic-surge/architecture/solution-report.html), open it in a browser) draws the same architecture with the official AWS icons, and lets you show each path, each build phase, or play one customer's journey step by step.

## 4. Every service and its job

| Service | Its job in HailWatch | What it stops | The one setting |
|---|---|---|---|
| **Route 53** (taught) | latency routing to the nearer Region, failover when one is unhealthy | customers sent to a dead Region | health check on each Regional API; failover record set |
| **Route 53 DNSSEC** (taught) | signs the zone so resolvers can detect forged answers | DNS spoofing sending customers to a fake upload page | KMS key-signing key; DS record at the registrar |
| **CloudFront** (taught) | serves the web app and cached content from the edge | every page view hitting the origin during the surge | origin access control on the S3 origin; cache policy |
| **Global Accelerator** (taught) | two static anycast IPs for partner traffic, with endpoint health and fast failover | partners pinning IPs that change, and slow failover caused by DNS caching | endpoint groups in both Regions, with traffic dials |
| **ALB** (taught) | HTTPS (layer 7) routing to the web and report services | — | listener rules by path |
| **NLB** (taught) | TCP (layer 4) for the partner claims feed | — | TCP listener, cross-zone on |
| **API Gateway** (taught) | the customer API, response streaming, throttling | unmetered, unbounded calls | usage plan per insurer; integration response mode STREAM |
| **Internet Monitor** (taught) | internet performance and availability between customers' cities and networks and HailWatch | guessing whether "slow" is the internet | monitor on the CloudFront distribution and the VPCs |
| **Network Synthetic Monitor** (taught) | round-trip time and packet loss from an AWS subnet to the partner insurers' IPs | blind spots on the partner link | probe from each Region's subnet to the partner IP |
| **ACM** (reused) | TLS certificates for the custom domains | — | DNS validation |
| **Lambda** (reused) | upload processing, quota checks, calls to Bedrock | — | response streaming on |
| **S3** (reused) | photos, web assets, finished reports | — | pre-signed uploads; lifecycle rule |
| **Rekognition** (AI) | photo triage | — | Custom Labels for real hail severity (gated) |
| **DynamoDB** (added) | token balances and the usage ledger, in both Regions | double-charging on retries | global table; conditional writes |
| **Amazon Bedrock** (AI) | the assessment text, streamed | — | invocation logging on |

## 5. Design rules (what people get wrong)

1. **Global Accelerator can't front API Gateway.** Its endpoints are ALBs, NLBs, EC2 instances and Elastic IPs. The API stays on its own Regional path, with Route 53 choosing the Region. Global Accelerator carries the ALB- and NLB-backed partner traffic.
2. **ALB and NLB have different jobs.** The ALB does HTTPS routing; the NLB does TCP for the partner feed. Don't force both into one path.
3. **DNS failover isn't instant.** Resolvers cache answers for the record's TTL, so some customers keep the old answer for a while. Global Accelerator fails over without waiting for DNS. That's the decision beat.
4. **General Rekognition labels can't judge hail severity.** A credible triage needs **Rekognition Custom Labels** trained on labelled hail photos, plus a human adjuster for uncertain or expensive cases. The lab gates Custom Labels because its inference is billed per hour while the model runs.
5. **Streaming has limits.** With API Gateway streaming there's no endpoint caching and no response mapping templates. The idle timeout is 5 minutes on Regional endpoints and 30 seconds on edge-optimised ones.
6. **Network Synthetic Monitor measures AWS to on-premises IPs,** not the customer's internet. That's why it watches the partner path and Internet Monitor watches customers.
7. **DNSSEC needs a domain you control.** Signing the zone isn't enough: the DS record must be added at the registrar.
8. **Tokens: reserve, then reconcile.** Reserve the expected tokens before calling the model, reconcile the actual count afterwards, and use an idempotency key so a retried request isn't charged twice.

## 6. The three AI features

**A · Photo triage** (S3 → Lambda → Rekognition → result in S3)
- Output: photo type, suspected damage, preliminary severity, confidence, recommended action.
- Anything uncertain or high-value goes to an adjuster.

**B · Streaming assessment with per-insurer token limits**
- Each insurer has a monthly allowance (example: A 100,000 · B 500,000 · C 1,000,000).
- The request flow:
  1. authenticate the insurer and identify it
  2. check its balance, then reserve tokens with a conditional write
  3. stream the Bedrock answer
  4. record the actual usage and release the rest of the reservation
- Past the quota, the API returns **429**, before any model call is made.

**C · "Is it us or the internet?"**
- Inputs: CloudWatch latency for API Gateway, Lambda and the ALB, plus Internet Monitor and Network Synthetic Monitor measurements.
- The AI writes the summary, and it must cite the evidence and say how sure it is. The rules it follows:

| Lambda duration | ALB target time | Internet Monitor | Synthetic path | Verdict |
|---|---|---|---|---|
| high | — | normal | — | **inside HailWatch:** the code |
| normal | high | normal | — | **inside HailWatch:** a backend service |
| normal | normal | degraded | — | **outside:** customers' internet path |
| normal | normal | normal | degraded | **the partner link:** check the measured path |

## 7. Multi-Region strategy and the failover test

- **Region A:** us-east-1. **Region B:** us-west-2.
- **Same in both Regions:** API Gateway, Lambda, ALB, NLB.
- **Shared across Regions:** the DynamoDB global table, and the photos (S3 replication).

The failover test, which is the episode's **stress test**:
1. Both Regions are healthy, and customers split by latency.
2. Mid-surge, Region A's API health check is made to fail.
3. Route 53 stops answering with Region A, and new lookups go to Region B (cached answers drain after the TTL).
4. Global Accelerator moves partner traffic to Region B on its own health checks, without waiting for DNS.
5. Uploads, assessments and token accounting carry on.

## 7b. What the test showed (2026-12-14, us-east-1 + us-west-2)

| Exhibit | Result |
|---|---|
| A | The zone's name server returns DNSKEY and RRSIG; the DS record for a registrar is produced. AD flag: needs that DS record at the parent (documented) |
| B | Second request: `X-Cache: Hit from cloudfront` |
| C | Region A broken at 00:22:01 (health endpoint 503); Route 53 answers with Region B from 00:22:51, **≈50 s** |
| D | Global Accelerator: 10 of 10 from us-east-1 before; 10 of 10 from us-west-2 at 00:23:01, **≈60 s** |
| E | Rekognition: 5 labels, "queue for standard review" |
| F | Streamed assessment for insurer-a with the ledger line (reserved 400, used 90); model stand-in (quota) |
| G | insurer-c refused with 429 after 3 calls, before any model call; the same Idempotency-Key: 200 then 409 |
| H | Slow backend: Lambda p90 2,513 ms → "inside HailWatch: the code" (rule table; model summary not captured) |
| I | Partner path: 0% loss, 1.2 ms healthy; 100% loss broken → "the partner link" |
| J (new) | **The surge broke on a quota.** 12,899 of 18,851 requests got 502: the account's Lambda concurrency limit was 10 (11,547 throttles in 5 minutes) |

**What it means.** DNS failover took about 50 seconds and Global Accelerator about 60 in this test, and both kept the app reachable. But the surge itself failed first on something no diagram shows: a service quota. Check Lambda concurrent executions (and API Gateway, Bedrock and DynamoDB quotas) in Service Quotas before the storm season. Also: Network Synthetic Monitor probes run from private interfaces, so they measure private partner paths (VPN, Direct Connect), not public IPs without NAT.

## 8. Build phases (each one ends in something you can show)

| Phase | Build | Deliverable | Episode exhibit |
|---|---|---|---|
| 1 · The app | S3 uploads, Lambda, ACM, a basic API Gateway API and an ALB in Region A | a working app in one Region | — |
| 2 · Global front door | Route 53 zone with latency and failover records, DNSSEC, CloudFront, Global Accelerator with the ALB and NLB | reachable worldwide on the custom domain | **A** DNSSEC-validated answer · **B** CloudFront edge hit |
| 3 · Two Regions | Region B, health checks, the failover records | a Region-failure test | **C** health check fails, the answer changes · **D** Global Accelerator moves traffic |
| 4 · Photo triage | Rekognition flow, results in S3 | AI triage of an uploaded photo | **E** triage result |
| 5 · Streaming API with quotas | API Gateway streaming, Lambda, DynamoDB ledger, Bedrock | a multi-insurer AI API | **F** streamed answer · **G** 429 past the quota, with the ledger |
| 6 · Network diagnosis | Internet Monitor, Network Synthetic Monitor, simulated incidents, AI summary | "us or the internet", with evidence | **H** slow-backend scenario · **I** external-network scenario |

## 9. What the lab contains

```text
labs/aws-security-labs/aws-trk1-network-security/AWS-TRK1.04-global-traffic-surge/
├── README.md              # what it builds, cost gates, verify, tested results
├── console-guide.md       # the same build by clicking
├── COST.md
├── architecture/          # this report's diagram, ADRs (CloudFront vs Global Accelerator, ALB vs NLB)
├── terraform/             # global (Route 53, DNSSEC, CloudFront, GA) + one module per Region + ai + monitoring
├── app/                   # upload, triage, streaming quota API, incident summary
└── scripts/
    ├── verify.sh          # A–I with real output
    ├── surge.sh           # load test
    └── teardown.sh
```

**Cost gates** (all off by default):
- `enable_global_accelerator`
- `enable_second_region`
- `enable_dnssec` (needs a registered domain)
- `enable_custom_labels` (billed per hour while running)
- `enable_internet_monitor`

Run the test in a short window, then tear everything down.

## 10. Still to decide or check
- Confirm each us-east-1 price on the AWS pricing pages before quoting a figure in the episode.
- DNSSEC is shown on a never-delegated `.example` zone (RRSIG and DNSKEY from its own name server). The AD flag needs the DS record at a registrar: a documented step for viewers who own a domain.
- The overlap with GCP T1·02 (a retailer's global AI app at the edge): same service family, different company and problem. Keep the scripts' wording distinct.

## Sources
- [API Gateway response streaming for REST APIs (Nov 2025)](https://aws.amazon.com/about-aws/whats-new/2025/11/api-gateway-response-streaming-rest-apis/) · [streaming limits](https://docs.aws.amazon.com/apigateway/latest/developerguide/response-transfer-mode.html)
- [How Network Synthetic Monitor works](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/nw-monitor-how-it-works.html)
