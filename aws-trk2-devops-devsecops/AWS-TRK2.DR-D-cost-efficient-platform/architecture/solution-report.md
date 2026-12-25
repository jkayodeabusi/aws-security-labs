# AWS-TRK2.DR-D · Designing a Cost-Efficient AWS Delivery Platform for AI Apps

**Solution report** · status: built, tested and torn down 2026-12-25 (us-east-1) · results are real lab output (exhibits A–L) · the $4,001 platform is a cost model, not something we ran

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | the CFO. Inner shape: the measurement (the bill) |
| **The problem** | the platform works, and its bill is almost three times the budget |
| **What must stay true** | every dollar has an owner, and a person hears about a problem before the month is over |
| **Track and tags** | Track 2 · Design Room D (Ship It) · DevOps + Security |

---

## 1. The business scenario

Pipelines, containers, a Kubernetes cluster for each environment, and a claims assistant that answers 400,000 questions a month. Everything works. Then finance opens the bill. The CFO asks:

> Who spent it? What will it cost after you redesign it? And how do I find out next time, before the month is over?

## 2. One service, from request to bill

1. **A team asks for a service.** It gives an owner, a budget and a runtime. Without those, the plan is refused.
2. **It runs where it's cheap.** Bursts go to Lambda, steady work goes to Fargate. Dev sleeps at night.
3. **It asks the AI a question,** and sends only the chapters that matter, through its own team's profile.
4. **The bill arrives with labels on it.** Budgets and Anomaly Detection tell a person.
5. **The cost model is checked** by a second calculator.
6. **The next day, real use corrects it.** Compute Optimizer reads the metrics.

## 3. Architecture

```mermaid
flowchart LR
  team(["A team"]) -- "① owner, budget, runtime" --> gate{"Golden path"} --> lam["Lambda on Arm"]
  gate --> far["② Fargate Spot<br/>sleeps at night"]
  app["Claims assistant"] -- "③ 406 tokens" --> prof["Inference profile<br/>Team tag"] --> bed["Amazon Bedrock"]
  lam & far & bed --> bill["The bill, with tags"] --> bud["④ AWS Budgets"] --> sns["SNS"] --> cfo(["CFO"])
  bill --> ano["Anomaly Detection"] --> sns
  model["⑤ Cost model"] -.-> calc["Pricing Calculator"]
  opt["⑥ Compute Optimizer"] -.-> model
```

**Separate paths:** alerts tell people. Nothing in this design switches a service off by itself.

## 4. Services

| Service | Job here | What it stops | The one setting | Role |
|---|---|---|---|---|
| AWS Budgets | compares the bill with the signed number | a surprise at the end of the month | the forecast alert | taught |
| Cost Anomaly Detection | finds days that aren't normal | a leak that stays under the budget | the minimum in dollars | taught |
| Cost categories and tags | put names on the bill | "nobody knows whose this is" | the Team tag, set by the module | taught |
| AWS Pricing Calculator | a second opinion on our sums | a wrong price in a spreadsheet | the same quantities as the model | taught |
| Savings Plans | a discount for a promise | paying the full price for a steady base | when: last | taught |
| Compute Optimizer, Cost Optimization Hub | compare size with real use | servers that are too large | opt in, then wait | taught |
| Service Quotas | know the limit | a release that stops at a quota | the alarm at 80% | taught |
| Bedrock inference profile | one way to the model per team | a shared AI bill with no owner | the Team tag | AI |
| Lambda, Fargate, scheduled scaling, Well-Architected Tool | the platform itself and its review | | | reused |

## 5. The decisions

| | Decision | Why |
|---|---|---|
| Repositories | one for the platform, one for each service | the bill is decided in one module |
| Runtimes | Lambda for bursts, Fargate for steady work, EKS only when Kubernetes is needed | measured: Lambda is cheaper below about 14 million of these jobs a month |
| Environments | only production is awake at night | 60 of 168 hours are office hours |
| AI | small question, small model, own profile | tokens are the biggest line |
| Commitments | last | 82% comes from cleaning up; a Savings Plan would add about $60 a month |

Each one is written out in the lab's `docs/adr/`, with what we accept and what would change our mind.

## 6. Design rules

- **Billing data isn't live.** AWS updates it up to three times a day. ([Budgets](https://docs.aws.amazon.com/cost-management/latest/userguide/budgets-managing-costs.html))
- **A tag counts from the day you activate it.** Do it on day one. ([Cost allocation tags](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/cost-alloc-tags.html))
- **Give an anomaly alert a minimum in dollars.** +1,245% can be $2.99.
- **The default log retention is forever.** The module sets it. ([Log retention](https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/Working-with-log-groups-and-streams.html))
- **More memory can be cheaper on Lambda.** It also gives you more CPU. ([Memory](https://docs.aws.amazon.com/lambda/latest/dg/configuration-memory.html))
- **Spot can be taken back with two minutes' warning.** Dev only. ([Fargate Spot](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/fargate-capacity-providers.html))
- **Count tokens before you ship.** It's free. ([CountTokens](https://docs.aws.amazon.com/bedrock/latest/userguide/count-tokens.html))

## 7. The AI features

- **AI in the product:** the claims assistant is the biggest line on the bill. Choosing chapters takes one question from 3,450 tokens to 406 (D). The team's own inference profile puts a name on the tokens (H).
- **AI as the teammate:** an AI assistant drafted the cost model. AWS's calculator confirmed its prices and sums to the cent (I). Compute Optimizer had no findings yet (K), so nobody has confirmed the **quantities**.
- **Looked at, not used:** AWS Ops Agent for FinOps (preview) needs access to the whole organization.

## 8. The stress test

Ten times the questions: 4 million a month. **Result (L):** as built, $20,633. Redesigned, $1,807, which is 120% of the budget. So the design holds the growth down, and it still needs the alert, because somebody has to decide what happens next.

## 9. Build phases and results (2026-12-25, us-east-1)

| Phase | Build | Exhibit | What happened |
|---|---|---|---|
| 1 | budgets, anomaly alerts, cost category | A, B | real bill $13.53 on a $5 budget; six unusual days |
| 2 | golden path, hours, benchmark | E, F, G | asleep after 113 s, awake after 108 s; three wrong requests refused |
| 3 | tokens and profiles | D, H | 3,450 → 406 tokens; tagged call throttled (quota 0) |
| 4 | cost model and its checks | C, I, J, K, L | $4,001 → $717; the calculator agrees; no commitment yet |

**Not seen in this run:** an alert message in the queue, and a sorted cost category. Both need more time than we had. The console did show all three alerts as Exceeded.

## 10. The lab
Terraform (about 35 resources), `cost/model.json` with every quantity in plain sight, `scripts/lab.py`, five decision records, and a guide with every terminal and console screen. Gate: `enable_account_settings`.

## 11. To decide
- Who opens the alert, and what they may switch off.
- Your own quantities. Replace ours in `cost/model.json`.
- Whether the small model is good enough. We measured cost, not quality.

## 12. Sources
AWS documentation linked above, read 2026-12-25. Prices: AWS Price List, 2026-12-25, us-east-1; check before quoting. Results: this lab's own run.
