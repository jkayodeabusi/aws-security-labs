# AWS-TRK2.09 · Testing AWS Disaster Recovery and RTO/RPO with Fault Injection Service

**Solution report** · status: built, tested and torn down 2026-12-25 (us-east-1 and us-west-2) · results are real lab output (exhibits A–I)

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | the regulator, with a signed page. Inner shape: the clock |
| **The problem** | there's a disaster recovery plan, and nobody has ever tried it |
| **What must stay true** | customers are back within 15 minutes (RTO), and at most 1 minute of work is lost (RPO) |
| **Track and tags** | Track 2 · Block E (Secure the Chain, Run and Recover) · DevOps + AI |

---

## 1. The business scenario

Halcyon takes claims day and night from us-east-1. A small copy of the service is awake in us-west-2. The regulator doesn't want to read the plan:

> Don't tell me. Show me. Break a zone. Break the Region. And I'll look at the clock.

## 2. One claim, on the worst day

1. **We break it.** Fault Injection Service terminates every server in us-east-1 and refuses new ones.
2. **If it's only one zone,** a zonal shift leads traffic away. No plan needed.
3. **The claim is already in Oregon.** The global table copied it, about a second after it was saved.
4. **A person says "we go".** The recovery plan runs from us-west-2: grow the servers, then move the customers.
5. **The next claim is saved in us-west-2.** The clock stops.
6. **Later, everybody goes home** with the same plan, the other way round.

## 3. Architecture

```mermaid
flowchart LR
  c(["Customers"]) --> dns["Route 53"]
  dns -- "today" --> e["us-east-1<br/>load balancer + 3 servers"]
  dns -. "⑤ after the plan" .-> w["us-west-2<br/>load balancer + 1 server, grows to 3"]
  e --> t1[("DynamoDB")] -- "③" --> t2[("the copy")]
  w --> t2
  fis["① Fault Injection Service"] -.-> e
  zs["② Zonal shift"] -.-> e
  plan["④ ARC Region switch"] --> w
  plan --> dns
```

**Separate paths:** the plan runs in the standby Region. The broken Region isn't needed for any step.

## 4. Services

| Service | Job here | What it stops | The one setting | Role |
|---|---|---|---|---|
| AWS Fault Injection Service | breaks one named thing, for a set time | an accident that looks like a test | the stop condition | taught |
| AWS Resilience Hub | compares the design with the signed numbers | forgetting procedures and alarms | the policy | taught |
| ARC zonal shift | leaves one zone | searching for the cause while customers wait | the expiry | taught |
| ARC Region switch | runs the recovery plan, there and back | forty steps in an old document | run it from the Region that's alive | taught |
| DynamoDB global tables | copy every claim | an empty cabinet on the other side | a second behind, or strict | taught |
| Aurora Global Database (gate) | the same for a relational database | the same | switchover or failover | taught |
| Elastic Disaster Recovery (gate) | copies an old server's disk | losing what nobody can rebuild | drills, on a date | taught |
| Bedrock fallback | other Region, smaller model, saved sentence | an error page | the last step needs no model | AI |
| Route 53, EC2 Auto Scaling, load balancers, CloudWatch | the service itself | | | reused |

## 5. The decision

| | A month, lab sizes | When the Region dies | What it asks of you |
|---|---|---|---|
| Pilot light | $135.67 | start every server first | patience |
| **Warm standby** | **$142.44** | one server answers, the plan adds the rest | a tested plan |
| Active-active | $155.98 | nothing to start | an application that can live with two writers |

Warm standby met 15 minutes with 14 to spare. If the signed number were 30 seconds, we'd choose differently.

## 6. Design rules

- **Watch what customers get, not what servers say.** 3 of 3 healthy, and a third of the claims failed.
- **Two actions for a lost Region:** terminate the servers **and** refuse new ones. ([FIS actions](https://docs.aws.amazon.com/fis/latest/userguide/fis-actions-reference.html))
- **Start the plan from the Region you're going to.** ([Region switch](https://docs.aws.amazon.com/r53recovery/latest/dg/region-switch.html))
- **Grow first, then move.** Otherwise everybody lands on one server.
- **A copy isn't a backup.** A wrong delete is copied too, so the table also has point-in-time recovery.
- **In the default mode, the last writer wins.** ([Global tables](https://docs.aws.amazon.com/amazondynamodb/latest/developerguide/V2globaltables_HowItWorks.html))
- **Missing data is bad news** for an alarm on the copy.
- **Practise the way home.**

## 7. The AI features

- **AI in the product:** the claims assistant tries three models in two Regions and ends with a sentence that people approved (I).
- **AI as the teammate:** an assistant drafted the game-day plan. Resilience Hub and the first run corrected it. The lab's `docs/gameday-plan.md` shows what it had missed.

## 8. The stress test

The copy to us-west-2 stops. **Result (F):** no customer failed, no server was red, and 344 of 360 saved claims were missing in us-west-2 (88 s of work, signed 60). The metric had no number at all. **RPO missed.**

## 9. Build phases and results (2026-12-25)

| Phase | Build | Exhibit | What happened |
|---|---|---|---|
| 1 | the service in two Regions, the global table | A | 38 of 100 on paper; "Region" breached |
| 2 | the red button and three experiments | B | a third of the claims failed; over 20 s after the shift |
| 3 | the recovery plan | C, D, E | RTO 71 s; 0 of 103 lost; 0 of 925 failed on the way home |
| 4 | the hard parts | F, G, H, I | copy test missed; Aurora 47 s and 46 s; the old server's twin ran after 7.6 minutes; the fallback answered |

**Read the 71 seconds with care.** The script decided at once. The other 14 minutes are for people.

## 10. The lab
Terraform (68 resources, 98 with both gates), one module used twice, `scripts/lab.py`, the game-day plan, and a guide with every terminal and console screen. Gates: `enable_aurora_global`, `enable_drs`. No domain and no Bedrock quota needed.

## 11. To decide
- The alarm on the copy: missing data counts as bad, or a test claim every minute. Not built yet.
- Who may say "we go", also at night.
- Server quotas in us-west-2. A plan can't grow what the account isn't allowed to have.

## 12. Sources
AWS documentation linked above, read 2026-12-25. Prices: AWS price pages, 2026-12-25; check before quoting. Results: this lab's own run.
