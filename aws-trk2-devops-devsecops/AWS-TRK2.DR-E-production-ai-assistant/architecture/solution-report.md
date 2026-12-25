# AWS-TRK2.DR-E · Designing a Production AI Assistant on AWS: Cost, Latency and Safety

**Solution report** · status: built, tested and torn down 2026-12-25 (us-east-1) · results are real lab output (exhibits A–H) · the models are small open ones in the lab's own containers

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | the architecture review board. Inner shape: cross-examination |
| **The problem** | the claims assistant works in every demo, and nobody has proved that it may talk to customers |
| **What must stay true** | every part of the design has a reason and a number |
| **Track and tags** | Track 2 · Design Room E (Secure the Chain, Run and Recover) · DevSecOps + AI |

---

## 1. The business scenario

A customer writes at night: a tree is on the car. The assistant should explain the policy in seconds, never show another customer's data, and still answer when a server has just died. The board looks at the design and asks one question about each part:

> Why this, and can you prove it?

So we built it twice. **Minimal** is the demo most teams start with. **Full** is the one we defend. Both get the same 40 questions and the same 12 attacks.

## 2. One question, step by step

1. **A customer asks.** The load balancer picks one of two servers, in two zones. Neither can reach the internet.
2. **The guardrail reads the question.** Tricks, other customers and fraud tips stop here.
3. **The cache looks for the same meaning,** and only among customers with the same policy terms.
4. **If it's new, the model answers.** It sees this customer's terms and two chapters. If it fails, the small model answers.
5. **The guardrail reads the answer.** Is it supported by those chapters?
6. **A log line keeps the times,** and none of the words.

## 3. Architecture

```mermaid
flowchart LR
  c(["Customer"]) -- "①" --> alb["Application Load Balancer"]
  subgraph priv["Private subnets, 2 zones, no route to the internet"]
    app["Assistant<br/>2 tasks on ECS"]
    big["Large model"]
    small["Small model<br/>plan B"]
  end
  alb --> app
  app -- "② ⑤" --> g["Bedrock Guardrails"]
  app -- "③" --> v["S3 Vectors<br/>semantic cache"]
  app -- "④" --> big -.-> small
  app -- "⑥" --> l["CloudWatch Logs"]
  fis["Fault Injection Service"] -.-> app
  alb --> m["The demo<br/>1 task, public subnet"]
```

**Separate paths:** the demo shares the load balancer and nothing else that matters. The arrows to AWS services go through VPC endpoints.

## 4. Services

| Service | Job here | What it stops | The one setting | Role |
|---|---|---|---|---|
| VPC endpoints (PrivateLink) | private doors to six AWS services | data leaving to an address nobody chose | the endpoint policy | reused |
| Amazon Bedrock Guardrails | checks the question and the answer | tricks, other customers' data, made-up answers | topics in your own words | AI |
| Amazon S3 Vectors | the semantic cache | paying and waiting twice | the distance, and the filter on policy terms | AI |
| Model routing, in the app | picks the model | a big model for small talk | off, until a test says on | AI |
| Amazon ECS on Fargate | two tasks in two zones | one server's bad day | desired count 2 | reused |
| AWS Fault Injection Service | stops a task on purpose | learning it from customers | the target | reused |
| Amazon CloudWatch Logs | times and tokens of every answer | reading private messages to debug | what you leave out | reused |
| AWS Well-Architected Tool | the reviewer's list | forgetting the boring parts | honest answers | reused |

## 5. The decisions

| | Decision | What proved it | What would change our mind |
|---|---|---|---|
| [ADR 1](../docs/adr/0001-no-way-out.md) | no route to the internet | A | the assistant needs an outside service |
| [ADR 2](../docs/adr/0002-the-check-is-outside-the-model.md) | the safety check is outside the model | D | |
| [ADR 3](../docs/adr/0003-who-may-share-an-answer.md) | a cached answer belongs to policy terms | E, F | answers hold personal data |
| [ADR 4](../docs/adr/0004-no-small-model-yet.md) | no small model yet | C | a small model that passes the same 40 questions |
| [ADR 5](../docs/adr/0005-two-zones-and-a-plan-b.md) | two zones, two models, one saved sentence | G | very little traffic |
| [ADR 6](../docs/adr/0006-where-people-stay-in-charge.md) | people decide what's hard to undo | | the same decision, the same way, for months |

## 6. Design rules

- **Don't give the model what it must not say.** It's stronger than any instruction.
- **Private DNS for an endpoint counts for the whole VPC.** Check who else lives there. ([PrivateLink](https://docs.aws.amazon.com/vpc/latest/privatelink/privatelink-access-aws-services.html))
- **Containers without internet need three doors to start:** two for ECR and one for S3. ([ECR endpoints](https://docs.aws.amazon.com/AmazonECR/latest/userguide/vpc-endpoints.html))
- **A guardrail works with any model.** ([ApplyGuardrail](https://docs.aws.amazon.com/bedrock/latest/userguide/guardrails-use-independent-api.html))
- **Filter inside the vector search, not after it.** ([Metadata filtering](https://docs.aws.amazon.com/AmazonS3/latest/userguide/s3-vectors-metadata-filtering.html))
- **An error isn't a pass.** A security test must stop when the target is down.

## 7. The AI features

- **AI in the product:** the assistant, with a semantic cache, model routing and a guardrail behind private endpoints.
- **AI as the teammate:** in delivery, operations and recovery. ADR 6 says what AI may do and what a person decides.

## 8. The stress test

One cache for everybody. **Result (F):** the home customer was told that the deductible is $500. It's $1,000. The wrong answer took 0.3 seconds, the right one 3.8. A speed chart would call the bug an improvement.

## 9. Build phases and results (2026-12-25, us-east-1)

| Phase | Build | Exhibit | What happened |
|---|---|---|---|
| 1 | network and endpoints | A | the full version has no public address and no route out |
| 2 | guardrail | D | attacks that got something out: 7 of 12 against 0 of 12 |
| 3 | cache and routing | B, C, E, F | 36 of 40 right in both; 7.7 s against 1.1 s; routing dropped to 31 of 40 and is off |
| 4 | break it and review it | G, H | 51 of 60 failed against 0 of 94; high risks 24 against 18 |

**The bill.** Servers: about $161 a month against $378. For 1,000 questions at Bedrock list prices: $1.01 against $0.14 for the model plus $0.55 for the guardrail. The full version isn't the cheap one.

**Read the speed with care.** Half of the questions were repeats, on purpose. Without the cache, expect about 4 seconds.

## 10. The lab
Terraform (71 resources), two container images built by CodeBuild, `scripts/lab.py`, six decision records, and a guide with every terminal and console screen. Gate: `profiles` builds one version or both. No Bedrock model quota needed.

## 11. To decide
- The 18 high risks that are left. Sign-in and HTTPS come first.
- Four of 40 answers are wrong. Is that good enough for customers, or only for staff?
- Which hosted model to use. Run the same 40 questions first.

## 12. Sources
AWS documentation linked above, read 2026-12-25. Prices: AWS price pages, 2026-12-25, us-east-1; check before quoting. Results: this lab's own run.
