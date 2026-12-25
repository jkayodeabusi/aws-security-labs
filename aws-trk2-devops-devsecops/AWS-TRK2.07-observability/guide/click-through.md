# AWS-TRK2.07 · Click-through guide: Troubleshooting a Slow AI App on AWS with CloudWatch and X-Ray

There are two ways through this lab, and both end in the same place:

- **Part A** runs it as code: Terraform builds the assistant and its monitoring, and `scripts/lab.py` slows it down and looks for the cause.
- **Part B** finds the same evidence in the AWS console, page by page.

Region: **US East (N. Virginia) us-east-1**. Each console step gives the click path first (search bar → service → left menu → page).

> **Screenshots:** captured 2026-12-25 from the lab's real objects, with account IDs, ARNs and trace IDs blurred. We deployed the lab twice that day, so times and addresses differ between pictures. Yours will differ too.

**The story in one line:** the canary says *it's slow*, the trace says *which step*, the log says *why*, and the change history says *who and when*.

# Part A · The infrastructure-as-code run

Run Terraform in `terraform/`, and everything else from the lab folder.

### A1. Plan
Copy `terraform.tfvars.example` to `terraform.tfvars`. Set `enable_ops_agent = true` only if you want step A9.

![Terminal: terraform plan, 76 resources to add](img/trk2-07-iac-01-plan.png)
*Captured 2026-12.*

### A2. Apply
About seven minutes. CodeBuild builds two images on the way: the assistant, and a model server with an open model inside.

![Terminal: images built, service running, canary created, apply complete](img/trk2-07-iac-02-apply.png)
*Captured 2026-12.*

### A3. Measure it while it's healthy
Do this first. If you don't know what normal looks like, you can't say what changed.

`setup` switches on Application Signals. `ask 6` asks six questions.

![Terminal: six right answers, average 3.9 seconds, promise kept](img/trk2-07-iac-03-ask-good.png)
*Captured 2026-12.*

`where` asks X-Ray the same thing, for every request of the last ten minutes. The model takes **94%** of the time. Retrieval and the tool take 3% each.

![Terminal: the model takes 94 percent of an average request](img/trk2-07-iac-04-where-good.png)
*Captured 2026-12.*

`trace` draws one request as a tree. Each step is indented under the one that called it.

![Terminal: the slowest healthy trace, 6,129 of 6,223 ms in the model](img/trk2-07-iac-05-trace-good.png)
*Captured 2026-12.*

> **Look at that number.** 6.2 seconds, and nothing was broken. The healthy average is fine, and the slowest answer already breaks the promise. That's why the objective says **95% of answers** and not "the average".

### A4. Slow it down
`fault on` changes one setting: every search now waits three seconds. It stands in for an index that's being rebuilt.

![Terminal: eight slow answers, average 6.3 seconds, promise broken](img/trk2-07-iac-06-fault.png)
*Captured 2026-12.*

### A5. Which step?
The same command as before. Compare the two trees: the model is where it was, and retrieval went from 45 ms to **3,054 ms**.

![Terminal: the slowest trace with the fault on, retrieval 3,054 ms](img/trk2-07-iac-07-trace-slow.png)
*Captured 2026-12.*

If you'd only looked at the biggest number, you'd have blamed the model. **Look for what changed, not for what's big.**

### A6. Why that step?
A trace says where. It doesn't say why. The retrieval function writes two numbers to its log: how long it waited, and how long it searched. `logs` asks Logs Insights for both, minute by minute.

![Terminal: waiting jumps from about 50 to 3,025 ms, searching stays at 5 ms](img/trk2-07-iac-08-logs.png)
*Captured 2026-12.*

The search takes 5 ms. It's the waiting. A bigger function wouldn't help here, and neither would a faster table.

### A7. Is it the model?
Ask it. The model server publishes its own numbers, and a collector sends them to Managed Prometheus.

![Terminal: tokens read and written per second, nothing waiting](img/trk2-07-iac-09-model.png)
*Captured 2026-12.*

Zero requests are waiting, so the model isn't queuing.

### A8. Who noticed first?
Nobody had to call. The canary asks its question every two minutes, and two failures in a row switch on the alarm.

![Terminal: three failed canary runs and the alarm](img/trk2-07-iac-10-canary.png)
*Captured 2026-12.*

> **Read it carefully.** The first failure (01:52:01) started 38 seconds **before** we switched the fault on. It met our own test questions, and two questions at once share the same processors. One failure proves little. That's why the alarm waits for two.

`objective` creates the promise as a number, and asks how we're doing. This picture is from our second deployment, **before** the fault was on. Our own load tests alone had broken the promise.

![Terminal: 95 percent within 6 seconds is breached, 74.0 percent kept](img/trk2-07-iac-11-objective.png)
*Captured 2026-12.*

### A9. Let the agent look (optional, billed)
`investigate` gives AWS Ops Agent a **read-only** role and one question: is it the network, the retrieval, the tool or the model?

![Terminal: the agent names the overwritten setting, the user and the time](img/trk2-07-iac-12-agent.png)
*Captured 2026-12. We shortened the output.*

It took 397 seconds. It named the exact setting, who changed it, and that the change came from a script and not from Terraform.

We ran it a second time on the second deployment, after sending far more questions. This time the main cause was a different one: **our own load test** had overloaded the model server. The delay came second. We hadn't noticed. See step 12.

### A10. What does tracing cost?
![Terminal: 100 percent of a million requests costs 4.50 dollars, 10 percent is free](img/trk2-07-iac-14-cost.png)
*Captured 2026-12. Check the price page before you quote it.*

Recording fewer requests is one setting. But who reads that setting? We set the rule to 5% and sent 20 questions, twice.

![Terminal: at 5 percent the gateway keeps 18 of 20, the app keeps 1 of 20](img/trk2-07-iac-13-sampling.png)
*Captured 2026-12.*

**Whoever sees the request first makes the decision, and everybody behind follows it.** Here that's API Gateway. At our small traffic it kept 18 of 20, even seven minutes after the change. When we switched the gateway's tracing off, the app made the decision and kept 1 of 20.

And look at the other number: 12 of those 20 answers were too slow. With one trace left, you probably don't have the slow one. That's what a low percentage costs you.

> **What we got wrong first.** For hours, the app ignored the rule completely: it kept 10 of 10 at **0%**. Our web server (gunicorn) starts a copy of itself, and the part that reads the sampling rules didn't survive the copy. So the app stayed on its built-in default: one request a second, plus 5%. We changed to a server that doesn't copy itself (waitress), and made the app wait for the CloudWatch agent. After that it kept 0 of 12 at 0%, and 12 of 12 at 100%. **Test your sampling rule. Don't just set it.**

### A11. Clean up
`fault off` if you want to see it recover first. Then `cleanup`, then `destroy`.

![Terminal: cleanup, then 77 resources destroyed](img/trk2-07-iac-15-destroy.png)
*Captured 2026-12.*

# Part B · The same evidence in the console

### Step 1. Ask as an adjuster
Open the `url` that Terraform prints, in a browser. Press **Ask**. The page shows how long it took.

![The claims assistant page with a right answer after 2.5 seconds](img/trk2-07-step-01-page.png)
*Captured 2026-12, fault off.*

*Matching code:* `app/assistant/`, and `aws_api_gateway_stage.live` in `app.tf`.

### Step 2. The service: Application Signals
**Search `CloudWatch` → left menu Application Signals (APM) → Services.** Nobody typed this list. CloudWatch builds it from the traces.

![CloudWatch Services list with the assistant marked unhealthy](img/trk2-07-step-02-services.png)
*Captured 2026-12. The other services belong to labs TRK2.06 and TRK2.08.*

Click **halcyon-trk207-assistant**. Availability is 100% and there isn't one error. But **p99 is 8.2 seconds**. That's from our load tests, with the fault still off. Every light that watches for errors is green, and the adjusters are still waiting.

![The service page: no errors, 100 percent available, p99 latency 8.2 seconds](img/trk2-07-step-02-service-detail.png)
*Captured 2026-12.*

*Matching code:* the `OTEL_…` settings and the `cwagent` container in `app.tf`.

### Step 3. Make it slow
**Search `Systems Manager` → left menu Application Tools → Parameter Store → `/halcyon-trk207/retrieval-delay-seconds` → Edit → 3 → Save changes.** Ask again.

![The same question takes 6.4 seconds](img/trk2-07-step-03-ask.png)
*Captured 2026-12.*

*Matching code:* `aws_ssm_parameter.fault` in `app.tf`.

### Step 4. The map
**CloudWatch → left menu Application Signals (APM) → Trace Map.** Every arrow is a real call. You can show this picture to somebody who has never seen the code.

![Trace map: API Gateway, the assistant on Fargate, two Lambda functions and the model](img/trk2-07-step-04-map.png)
*Captured 2026-12.*

Click the **retrieval** node. Its latency climbs from almost nothing to three seconds, without a single fault.

![Trace map with the retrieval function selected, latency climbing to 3 seconds](img/trk2-07-step-04-trace-map.png)
*Captured 2026-12.*

### Step 5. One trace
**CloudWatch → left menu Application Signals (APM) → Traces.** Sort by response time and open the slowest. The bars are the story: retrieval, then a tiny tool call, then the model. The two long bars are about the same length, and only one of them is new.

![Trace timeline: retrieval 3.05 seconds, tool 25 ms, model 3.66 seconds](img/trk2-07-step-05-trace.png)
*Captured 2026-12.*

*Matching code:* `step()` in `app/assistant/app.py` makes the three named spans.

### Step 6. The canary and the alarm
**CloudWatch → left menu Application Signals (APM) → Synthetics Canaries → `halcyon-trk207-ask`.**

![Canary with 25 percent success over four runs](img/trk2-07-step-06-canary.png)
*Captured 2026-12.*

**CloudWatch → left menu Alarms → `halcyon-trk207-promise-broken`.** Two failed runs in a row, and it's on.

![The alarm in ALARM state after two failed runs](img/trk2-07-step-06-alarm.png)
*Captured 2026-12.*

To make one: **Synthetics Canaries → Create canary**, then **Alarms → Create alarm** on `SuccessPercent`.

*Matching code:* `canary/python/canary.py`, `aws_synthetics_canary.ask` and `aws_cloudwatch_metric_alarm.canary` in `observe.tf`.

### Step 7. The promise as a number
**CloudWatch → left menu Application Signals (APM) → Service Level Objectives (SLO).** The goal is 95%, and after our load tests we're at 72.9%. The **error budget** is what you may miss: 5 answers in 100. Ours is overspent more than four times.

![SLO page: goal 95 percent, attained 72.9 percent, budget at minus 440 percent](img/trk2-07-step-07-slo.png)
*Captured 2026-12, some minutes before the terminal picture, so the number moved.*

To make one: **Create SLO → Service operation → `POST /ask` → Latency → 6,000 ms → 95%**.

*Matching code:* `objective()` in `scripts/lab.py`. Terraform doesn't create this one.

### Step 8. How much to record
**CloudWatch → left menu Settings → X-Ray traces → Sampling rules tab.**

![Sampling rules: our rule at 5 percent, and the default rule](img/trk2-07-step-08-sampling.png)
*Captured 2026-12.*

Our rule says 5%. That's what we asked for, not what we got: with the gateway's tracing on, 18 of 20 were still recorded (A10). To let the app decide: **API Gateway → APIs → your API → Stages → `live` → Logs and tracing → Edit → X-Ray tracing off.** You lose the gateway's own step in the trace.

*Matching code:* `aws_xray_sampling_rule.assistant` in `observe.tf`.

### Step 9. The log
**CloudWatch → left menu Logs → Logs Insights.** The console now opens this as **Log Analytics**. Choose the log group `/aws/lambda/halcyon-trk207-retrieval` under **Query scope**, paste this, press **Run**:

```text
filter event = "retrieval"
| stats count(*) as searches, avg(index_wait_ms) as waiting, avg(search_ms) as searching by bin(5m) as minute
| sort minute desc
```

![Log query: waiting climbs to 3,023 ms, searching stays under 10 ms](img/trk2-07-step-09-logs.png)
*Captured 2026-12.*

It only works because the function writes its numbers as JSON. A sentence in a log can be read. A field can be counted.

*Matching code:* the `print(json.dumps(…))` line in `app/retrieval/handler.py`.

### Step 10. The model's own numbers
**Search `Amazon Prometheus` → left menu All workspaces → `halcyon-trk207`.** This page only shows that the workspace exists. The numbers come from its query address: `lab.py model` asks it, or a Grafana dashboard does.

![Amazon Managed Service for Prometheus workspace, active](img/trk2-07-step-10-prometheus.png)
*Captured 2026-12.*

**Managed Grafana** is in the code behind `enable_managed_grafana`. It needs IAM Identity Center, and our account doesn't have that, so we didn't run it.

*Matching code:* `aws_prometheus_workspace.this` in `observe.tf`, and the `otel` container in `app.tf`.

### Step 11. What the browser felt
**CloudWatch → left menu Application Signals (APM) → RUM → `halcyon-trk207`.** The canary is a robot in a data centre. RUM is a person with a laptop.

![CloudWatch RUM: one page view, loaded in 317 ms](img/trk2-07-step-11-rum.png)
*Captured 2026-12.*

The page itself loads in 317 ms, so the website isn't the slow part. Ours had one visitor. The **Http requests** tab stayed empty in our run, so we don't use it as evidence.

*Matching code:* `aws_rum_app_monitor.this` in `observe.tf`, and `app/assistant/page.html`.

### Step 12. AWS Ops Agent (optional)
**Search `Ops Agent` → left menu Agent spaces → `halcyon-trk207` → Launch via IAM.** The web app opens in a new tab: **Incidents → The claims assistant is slow**.

![The agent's second finding: our load test overloaded the model server](img/trk2-07-step-12-agent.png)
*Captured 2026-12. This is the second run.*

Read the root cause. "Overloaded by 9–13 requests a minute from the operator's workstation": that was us, testing. It then found the three-second delay as a second cause. It proposes a repair, and it says **not applied**.

*Matching code:* `investigate()` in `scripts/lab.py`, and `aws_devopsagent_agent_space.this`.

# Say it back
If you can answer these without looking, you can explain this lab:

1. The model takes most of the time. Why wasn't it the cause?
2. Availability was 100% and there were no errors. What was wrong, and which number showed it?
3. What does a trace tell you that a log doesn't, and the other way round?
4. Why does the alarm wait for two failed runs?
5. Why say "95% within 6 seconds" and not "6 seconds on average"?
6. Who decides whether a request is recorded, when the trace starts at API Gateway?
7. What did the agent find that we had caused ourselves?
