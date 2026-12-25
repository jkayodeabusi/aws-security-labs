# AWS-TRK2.07 · Troubleshooting a Slow AI App on AWS with CloudWatch and X-Ray

**Solution report** · status: built, tested and torn down 2026-12-25 (us-east-1) · results are real lab output (exhibits A–I)

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | the claims adjusters' manager. Inner shape: the measurement |
| **The problem** | the AI assistant is slow while customers wait on the phone, and four teams say it isn't them |
| **What must stay true** | 95% of answers within 6 seconds, and we know before the phone rings |
| **Track and tags** | Track 2 · Block E (Secure the Chain, Run and Recover) · DevOps + AI |

---

## 1. The business scenario

An adjuster types a question while a customer waits. The answer used to come quickly. The network team, the search team, the application team and the model team each look at their own dashboard, and each dashboard is green. The adjusters' manager asks:

> I don't need to know whose fault it is. Show me where the seconds go. And next time, I want you to call me.

## 2. One question's journey

1. **The question arrives at API Gateway.** The trace starts here.
2. **The assistant** (one container on Fargate) runs three steps, and gives each one a name.
3. **Retrieval** finds the policy clauses that match. This is where our delay sits.
4. **The model** writes the answer from the clauses and the customer's limits.
5. **A canary** asks the same question every two minutes, and an alarm watches it.
6. **AWS Ops Agent** reads the evidence and proposes a cause. It can't change anything.

## 3. Architecture

```mermaid
flowchart LR
  adj(["Adjuster"]) --> api["① API Gateway"] --> alb["Load balancer"] --> app["② Assistant · Fargate"]
  can["⑤ Canary"] --> api
  app --> ret["③ Retrieval · Lambda"] --> ddb[("DynamoDB")]
  app --> tool["Tool · Lambda"] --> ddb
  app --> model["④ Model server"]
  api -.-> xray["X-Ray"]
  app -.-> xray
  ret -.-> xray
  app -.-> sig["Application Signals"]
  model -.-> prom["Managed Prometheus"]
  can --> alarm["Alarm"] -.-> agent["⑥ AWS Ops Agent"]
```

**Separate paths:** a question takes the solid lines. The dashed lines are the evidence. If the evidence stops, the answers keep coming.

## 4. Services

| Service | Job here | What it stops | The one setting | Role |
|---|---|---|---|---|
| CloudWatch Synthetics | asks a real question every two minutes | hearing it from the customer first | the limit: 6 seconds, and the answer must be right | taught |
| Application Signals | finds the services, and measures the promise | "it feels slow" | the objective: 95% within 6 s | taught |
| AWS X-Ray | one trace for each question, step by step | four teams guessing | the sampling rule | taught |
| CloudWatch Logs Insights | says why a step is slow | buying a bigger server for a waiting problem | numbers written as JSON fields | taught |
| Amazon Managed Service for Prometheus | keeps the model server's own numbers | blaming the model without asking it | what the collector reads | taught |
| CloudWatch RUM | what a real browser felt | a fast server and a slow page | which pages it may report on | taught |
| AWS Ops Agent | reads all of it and names a cause | an evening of clicking | a read-only role | AI (cost gate) |
| Amazon Managed Grafana | one dashboard over all sources | | needs IAM Identity Center | in the code, **not run** |
| API Gateway, Fargate, Lambda, DynamoDB, CodeBuild | the assistant itself | | | reused |

## 5. The decision: record everything, or a sample?

| | Every request | A sample |
|---|---|---|
| The one slow request a customer calls about | it's there | probably not |
| Averages and percentiles | right | right, with enough traffic |
| Traces for 1 million answers a month | 1,000,000: about 4.50 dollars after the free 100,000 (check the price page) | 10%: inside the free amount |
| Noise | more to search | less |

For an assistant, one answer costs far more than one trace. **Start with everything, and sample when the bill or the volume asks for it.** Keep metrics for all requests either way: the objective and the alarm don't depend on traces being kept.

Sampling: whoever sees the request first decides. With a 5% rule, API Gateway kept 18 of 20 requests at our small traffic; with the gateway's tracing off, the app kept 1 of 20. Test the rule after you set it.

## 6. Design rules

- **Measure it while it's healthy.** You can't see a change without a "before".
- **Look for what changed, not for what's big.** The model was always the longest bar.
- **Promise a percentage, not an average.** Our healthy average was 3.9 s, and the slowest healthy answer was 6.2 s. ([Service level objectives](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch-ServiceLevelObjectives.html))
- **Name the steps.** `retrieval`, `tool` and `model` are three lines of code, and they're the whole diagnosis.
- **Write numbers as fields.** A log that can be counted answers "why". ([Logs Insights](https://docs.aws.amazon.com/AmazonCloudWatch/latest/logs/AnalyzingLogData.html))
- **Two failures, then the alarm.** One slow run proves little. ([Canaries](https://docs.aws.amazon.com/AmazonCloudWatch/latest/monitoring/CloudWatch_Synthetics_Canaries.html))
- **Your own tests are load.** See the stress test.

## 7. The AI features

- **AI as the workload:** every model call is a span with its name and its token counts, the same as any other step.
- **AI as the teammate (exhibit G):** the agent named the setting, the user and the time after 397 seconds.
- **Its limits:** its role is read-only, and it's billed by the second.

## 8. The stress test

Ask the agent a second time, after we had sent far more questions. **Result (H):** after 407 seconds it named **our own load test** as the main cause: 9–13 questions a minute were too much for one small model server, and 7 of 13 canary runs had failed. It put our three-second delay second. It was right, and we hadn't noticed.

## 9. Build phases and results (2026-12-25, us-east-1)

| Phase | Build | Exhibit | What happened |
|---|---|---|---|
| 1 | the assistant and its traces | A | average 3.9 s; the model takes 94% |
| 2 | canary, alarm, objective | E, F | alarm 2 min 51 s after the fault; 74.0% kept after our load tests |
| 3 | the fault, the trace, the log | B, C, D | 6.3 s; retrieval 45 → 3,054 ms; 3,025 ms of it is waiting |
| 4 | Prometheus, agent, sampling | G, H, I | nothing queued during the fault; two root causes in two runs |

The console view of the same run is in the lab's `guide/img/`.

## 10. The lab
Terraform (about 76 resources), an assistant with an open model inside, `scripts/lab.py`, and a guide with every terminal and console screen. Cost gates: `enable_ops_agent`, `enable_managed_grafana`.

## 11. To decide
- Who's called when the alarm goes off. The lab's alarm tells nobody.
- How much to record when real traffic arrives.
- Whether a load test may run against production. Ours looked like an outage.

## 12. Sources
AWS documentation linked above and in `facts.md`, read 2026-12-25. Results: this lab's own run.
