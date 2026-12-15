# AWS-TRK1.04 · Scaling an AWS AI App for a 40x Traffic Surge: Route 53, CloudFront and Global Accelerator

**Interactive solution report:** [open it in your browser](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.04-global-traffic-surge/architecture/solution-report.html) (architecture diagram, build phases and the real test results).

> [!NOTE]
> **What the recorded test run didn't show.** The model's own words: the test account's Bedrock quota was 0, so the assessment API used a labelled stand-in answer and the incident summary was skipped. The token ledger, the 429 quota, streaming, both failovers and the diagnosis rules are real. With Bedrock quota in your account, the same scripts produce them: check **Service Quotas → Amazon Bedrock → tokens per day** before you deploy.

**Episode:** Scaling an AWS AI App for a 40x Traffic Surge
**Track 1 · Networking and Security · Block A** · _HailWatch is a fictional company._

HailWatch runs hail-damage assessment for several insurers. A storm sends 40 times the normal traffic in two hours: photo uploads, AI assessments and status checks, from several countries. The COO wants three things to stay true through the shift: the app stays up if a Region fails, each insurer gets only the AI tokens it pays for, and when it's slow, the team can say whether the problem is HailWatch or the internet. This lab builds it in two Regions and produces the evidence.

> ⚠️ Billable. Read [COST.md](COST.md) first (≈ $0.35/hour with every option on), and run `scripts/teardown.sh` the same day.

## Services
| The shift | Service | What it does here |
|---|---|---|
| Where do customers land? | **Amazon Route 53** latency records + health checks | `api.<zone>` answers with the nearer healthy Region; a failed health check takes a Region out |
| Is the answer genuine? | **Route 53 DNSSEC** (KMS key-signing key) | Signs the zone: answers carry RRSIG records. The DS record at a registrar is a documented step |
| Who serves the web app? | **Amazon CloudFront** + S3 (origin access control) | The web app from the edge; repeat requests are cache hits |
| Partners pin IPs | **AWS Global Accelerator** | Two static anycast IPs in front of both Regions' load balancers, with fast failover |
| HTTPS and TCP | **Application Load Balancer**, **Network Load Balancer** | ALB for the app, NLB (static IPs) as the partner feed's TCP target |
| AI answers, streamed | **Amazon API Gateway** (REST, response streaming) + Lambda + **Amazon Bedrock** | `POST /v1/claims/analyze` streams the answer as it's written; per-insurer API keys and usage plans |
| Nobody overspends | **Amazon DynamoDB** global table | Token allowance per insurer: reserve before the model call (conditional write), reconcile after, idempotency key per request |
| Photos | S3 + Lambda + **Amazon Rekognition** | Uploaded roof photos are triaged with DetectLabels |
| Is it us or the internet? | **CloudWatch Internet Monitor**, **Network Synthetic Monitor** | Internet-side health for the distribution; packet loss and latency to the partner's IP |
| The AI teammate | `scripts/lab.py diagnose` + Bedrock | Code reads the metrics and applies a rule table; the model writes the summary, citing each number |

Reused: AWS Lambda, Amazon S3, Amazon VPC, CloudWatch, IAM, AWS KMS.

## What you build
| Piece | Range | Notes |
|---|---|---|
| Region A (us-east-1) | 10.80.0.0/16 | VPC, ALB → app Lambda, NLB → ALB, REST API (`/v1/health`, `/v1/claims/analyze`), analyze Lambda (Node.js, streaming) |
| Region B (us-west-2) | 10.81.0.0/16 | The same, from the same module |
| Global | — | Hosted zone (default `hailwatch-lab.example`, never delegated), health checks, latency records, DNSSEC, CloudFront + S3 web app, Global Accelerator, the token ledger (DynamoDB, replica in us-west-2), photo triage |
| Monitors | — | Internet Monitor on the distribution; a Network Synthetic Monitor probe from Region A to the partner IP (Region B's NLB) |

Three insurers are seeded with allowances: insurer-a 100,000 tokens, insurer-b 500,000, insurer-c 1,200 (so it runs out during the test).

## Before you start
- An AWS account you can bill, Terraform ≥ 1.6, AWS CLI v2, Python 3 with `boto3`.
- Two Regions: us-east-1 and us-west-2.
- Bedrock model access (optional). Without it, the analyze function streams a clearly labelled stand-in, and the token ledger still works.
- The first DynamoDB global table in an account creates a replication service role. If the apply fails on the replica with "security token invalid", wait a minute and apply again.

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars
terraform init
terraform apply      # CloudFront, the DynamoDB replica and Global Accelerator take the longest
```

## Prove it
```bash
scripts/verify.sh                     # exhibits A–G
```

Tested on 2026-12-14 (us-east-1 + us-west-2, every option on): **8 of 8 checks pass.**

| Exhibit | What the lab showed | Evidence file |
|---|---|---|
| **A** DNSSEC | The zone's own name server returns DNSKEY and RRSIG with the answer. The DS record for a registrar is produced (key tag 15008, algorithm 13, digest type 2). A validating resolver sets the AD flag only once that DS record is at the parent: a documented step, since `.example` can't be delegated | `A-dnssec.json`, `A-ds-record-for-registrar.json` |
| **B** The edge | Second request for the web app: `X-Cache: Hit from cloudfront` | `B-cloudfront.json` |
| **C** Latency routing | Asked from a us-east resolver, `api` answers with Region A; from a us-west resolver, Region B | `C-route53-answers-before.json` |
| **D** Static IPs for partners | Global Accelerator's two anycast IPs served 10 of 10 requests from us-east-1 | `D-global-accelerator-before.json` |
| **E** Photo triage | Rekognition returned 5 labels for the uploaded photo; action "queue for standard review" (severity needs Custom Labels) | `E-triage.json` |
| **F** Streaming with a ledger | insurer-a got a streamed assessment, ending with the ledger line: 400 tokens reserved, 90 used | `F-streamed-answer.txt` |
| **G** Quotas | insurer-c was refused with HTTP 429 after 3 calls, before any model call. A retry with the same Idempotency-Key got 200 then 409 (not charged twice) | `G-quota-429.json` |

The model was a labelled stand-in throughout: the test account's Bedrock quota is 0.

### The stress test: Region A fails mid-shift
```bash
scripts/verify.sh failover before
terraform -chdir=terraform apply -var fail_region_a=true    # Region A's health endpoint starts returning 503
python scripts/failover_watch.py "$(date -u +%H:%M:%S)"     # samples Route 53 and Global Accelerator every 10 s
scripts/verify.sh failover after
terraform -chdir=terraform apply                            # put it back
```
| Time (UTC) | What happened |
|---|---|
| 00:22:01 | Region A broken (apply started) |
| 00:22:51 | Route 53 answers `api` with Region B, even from a us-east resolver (**≈50 s**) |
| 00:23:01 | Global Accelerator serves partners only from us-west-2 (**≈60 s**) |

After: health checkers report Region A `Failure: HTTP Status Code 503` and Region B `Success`. Clients that cached the old answer keep it for up to the record's TTL (30 s); Global Accelerator's IPs never change, which is why partners use them.

### The surge, and what broke first
`scripts/verify.sh surge` (20 workers for 60 s on Region A's ALB): **12,899 of 18,851 requests got HTTP 502.** The account's Lambda concurrency limit was 10. Concurrent executions sat at 10, and Lambda throttled 11,547 invokes in one 5-minute window; the ALB turns each throttle into a 502. The first thing a 40x surge breaks is a quota nobody checked: raise **Lambda concurrent executions** in Service Quotas before the storm, and let CloudFront cache everything it can. Evidence: `J-surge-quota.json`.

### Is it us or the internet?
| Scenario | Measurements | Verdict (by code, from a rule table) |
|---|---|---|
| Healthy | Lambda p90 2 ms; partner path 0% loss, 1.2 ms round trip | no slowdown found |
| `slow_backend_ms=2500` | Lambda p90 2,513 ms; ALB target p90 2.5 s | inside HailWatch: the code |
| `partner_path_broken=true` | partner path 100% loss | the partner link |

The model's summaries weren't captured (Bedrock quota). Note: Network Synthetic Monitor probes run from private interfaces, so they measure private paths (VPN, Direct Connect). The lab uses Region A's NLB private address as the partner's private gateway; a public IP would show 100% loss without NAT.

## Click-through
[console-guide.md](console-guide.md) builds the same thing in the console, including Rekognition Custom Labels (look, don't run: it bills by the hour while the model is running).

## Clean up
```bash
scripts/teardown.sh
```

## Architecture pack
- [architecture/solution-report.html](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.04-global-traffic-surge/architecture/solution-report.html): the interactive diagram and report
- [architecture/adr-001-dns-vs-global-accelerator.md](architecture/adr-001-dns-vs-global-accelerator.md)
- [architecture/threat-notes.md](architecture/threat-notes.md)
- [architecture/diagram.md](architecture/diagram.md)
