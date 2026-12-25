# AWS-TRK2.08 · Self-Healing AWS Operations with Systems Manager and EventBridge

**Solution report** · status: built, tested and torn down 2026-12-25 (us-east-1) · results are real lab output (exhibits A–H)

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | the SRE lead. Inner shape: the shift, one night |
| **The problem** | 300 alerts a night. Most are noise, and most fixes are the same every time |
| **What must stay true** | a machine never makes a risky change alone, and every fix leaves a record |
| **Track and tags** | Track 2 · Block E (Secure the Chain, Run and Recover) · DevOps + Security |

---

## 1. The business scenario

The person on call sleeps badly and still misses the alerts that count. The SRE lead asks:

> Fix the problems we already know, without waking anyone. Ask a person before the risky ones. And tell me in the morning what happened, and who caused it.

## 2. One night on call

1. **Someone opens port 22 to the world.** EventBridge sees the call and starts a runbook, which closes it.
2. **The same thing happens a way the rule doesn't know.** AWS Config finds the open port and starts the same runbook.
3. **300 alerts arrive.** A pipe drops the noise, and a function opens one item for each cause.
4. **The claims lookup fails.** The alarm goes off. AWS Ops Agent finds the setting that somebody overwrote.
5. **The engineer reads one question and says yes.** A second runbook puts the old value back, and checks it.
6. **The servers get their security fixes,** one at a time, with no port open.

## 3. Architecture

```mermaid
flowchart LR
  sg["Production security group"] -- "① API call" --> eb["EventBridge rule"] --> close["Runbook: close-door"] --> sg
  sg -. "② state" .-> cfg["AWS Config rule"] -.-> close
  close --> oc["OpsCenter"]
  q["SQS: 300 alerts"] --> pipe["③ EventBridge Pipes"] --> fn["Lambda"] --> oc
  setting["Parameter Store"] --> lookup["Claims lookup"] --> alarm["CloudWatch alarm"]
  alarm -.-> agent["④ AWS Ops Agent"] -. proposes .-> person(["On-call engineer"])
  person -- "⑤ approves" --> restore["Runbook: restore-setting"] --> setting
  pm["⑥ Patch Manager"] --> srv["2 servers, nothing open"]
```

**Separate paths:** the agent's role can read and can't change. Only the runbooks have a role that changes things, and each step says exactly what.

## 4. Services

| Service | Job here | What it stops | The one setting | Role |
|---|---|---|---|---|
| Amazon EventBridge | starts a runbook when a call is made | an open door that waits for the morning | an event pattern for one call on one group | taught |
| Systems Manager Automation | runs the written fix | fixes from memory at 3 a.m. | the role each runbook runs with | taught |
| AWS Config | checks the state, whoever changed it | a way in that the event rule doesn't know | the remediation action | taught |
| EventBridge Pipes | filters 300 alerts | paying and paging for noise | the filter on severity | taught |
| OpsCenter | one item for each cause | the same problem reported 75 times | the deduplication string | taught |
| Patch Manager | installs security fixes | known holes | the baseline: 7 days after release | taught |
| Session Manager and Fleet Manager | a prompt with no open port | SSH keys and port 22 | the server's role | taught |
| License Manager | counts paid servers | a server that breaks the contract | the hard limit | taught |
| AWS Health and User Notifications | news from AWS, one inbox | looking for our bug in AWS's outage | which services and categories | taught |
| AWS Ops Agent | finds the cause of an unknown problem | hours of reading logs | a read-only role | AI (cost gate) |
| CloudWatch, SNS, Lambda, Parameter Store, Scheduler | the broken service and its alarm | | | reused |

## 5. The decision: runbook, runbook with approval, or agent

| | Runbook alone | Runbook that asks | Agent investigates |
|---|---|---|---|
| We know the problem | yes | yes | no |
| We know the fix | yes | yes | no |
| If the fix is wrong | easy to undo | customers notice | it can't fix, only propose |
| Time in our run | 7 s | 43 s after the yes | 6 min 27 s |
| Example | close port 22 | put a setting back | "why does the lookup fail?" |

When an agent finds the same cause twice, write the runbook. That's how the first column grows.

## 6. Design rules

- **The event rule needs a CloudTrail trail.** No trail, no event. ([CloudTrail events](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-service-event-cloudtrail.html))
- **Watch the call and the state.** The call is fast. The state catches everything else. ([Remediation](https://docs.aws.amazon.com/config/latest/developerguide/remediation.html))
- **Allow a list, don't ban one port.** The runbook closes everything open to the world that isn't on the list.
- **Automatic remediation needs a parameter called `AutomationAssumeRole`.** ([Auto remediation](https://docs.aws.amazon.com/config/latest/developerguide/setup-autoremediation.html))
- **Filter before code runs.** ([Pipe filters](https://docs.aws.amazon.com/eventbridge/latest/userguide/eb-pipes-event-filtering.html))
- **End every repair with a check.** Our second runbook calls the lookup before it says Success.
- **Amazon Linux 2023 is locked to its release.** A scan can say "nothing missing" on an old server. ([Deterministic upgrades](https://docs.aws.amazon.com/linux/al2023/ug/deterministic-upgrades.html))

## 7. The AI features

- **AI as the teammate (exhibit E):** AWS Ops Agent found the overwrite, the user and the time after 387 seconds, and proposed two ways back. It also noticed that the alarm topic has no subscribers.
- **Its limits:** the role is read-only, so a person or a runbook does the change.

## 8. The stress test

Switch the fast way off and open the door again. **Result (B):** AWS Config closed it after 2 minutes 51 seconds. It couldn't say who did it, only that it was open. So the slow way protects you, and the fast way also tells you who to talk to.

## 9. Build phases and results (2026-12-25, us-east-1)

| Phase | Build | Exhibit | What happened |
|---|---|---|---|
| 1 | event rule, runbook, Config rule | A, B, C | closed after 7 s and after 2 min 51 s; the item names the user |
| 2 | queue, pipe, function, OpsCenter | D | 300 alerts, 2 items |
| 3 | lookup, alarm, agent, approval | E, F | alarm after 88 s, cause after 387 s, repaired 43 s after the yes |
| 4 | servers, patches, licence, Health | G, H | 25 missing fixes → 0; third server refused; only our services' news reaches us |

The console view of the same run is in the lab's `guide/img/`.

## 10. The lab
Terraform (about 70 resources), two runbooks, two small functions, `scripts/lab.py`, and a guide with every terminal and console screen. Cost gate: `enable_ops_agent`.

## 11. To decide
- Who gets paged, and how: the lab's topic has no subscriber on purpose.
- Slack: the code is there, but it wasn't run.
- Which runbooks may run without an approval. Review the list every month.

## 12. Sources
AWS documentation linked above, read 2026-12-25. Results: this lab's own run.
