# AWS-TRK2.03 · Canary Deployments on AWS for EC2, Containers and Lambda: CodeDeploy, ECS, instance refresh, Beanstalk and AppConfig

**Solution report** · status: built, tested and torn down 2026-12-25 (us-east-1) · results are real lab output (exhibits A–K)

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | the Release Manager. Inner shape: the clock. Two releases go out on the same day |
| **The problem** | a release passed its health check, reached every customer, and then failed every hail claim |
| **What must stay true** | a bad release never reaches every customer, whatever it runs on, and nobody has to be watching |
| **Track and tags** | Track 2 · Block D (Ship It) · DevOps + AI |

---

## 1. The business scenario

One repair-estimate service runs four ways at Halcyon: in Lambda for the mobile app, in containers for the claims system, on servers for a partner that needs them, and on Elastic Beanstalk for a small team with no platform engineers. The new claims model and a fix ship on the same day.

The Release Manager asks for one thing:

> A bad release must never reach every customer: not on servers, not on containers, not on Lambda.

The bad release, 2.0.0, starts normally and answers its health check. It fails only on hail claims. Release 2.0.1 is the fix.

## 2. One release, step by step

1. **A small share first.** The new version gets about 10% of real requests (one server in four on EC2). The old version keeps the rest.
2. **The judge watches.** A CloudWatch alarm counts failed requests. Three in a minute is a failed release.
3. **If the alarm fires,** the service that moved the traffic moves it back by itself.
4. **If it stays quiet** for the whole canary, everyone gets the new version.
5. **A prompt is a release too.** AppConfig gives a new prompt and model to 5% of claims, chosen by claim ID, with the same alarm attached.
6. **The AI teammate** reads the alarm history and recommends. It has no permission to deploy or roll back.

## 3. Architecture

```mermaid
flowchart LR
  team["Release team<br/>2.0.0 (bad) · 2.0.1 (fix)"]
  team --> cd["① CodeDeploy<br/>10% for 3 min"] --> alias["Lambda alias: live"]
  team --> ecs["② ECS canary<br/>10% for 3 min"] --> alb["Load balancer<br/>blue 90% · green 10%"]
  team --> ib["③ Image Builder<br/>golden image"] --> asg["④ Instance refresh<br/>1 of 4, checkpoint"] --> alb
  team --> eb["⑤ Beanstalk<br/>traffic splitting 10%"]
  team --> ac["⑥ AppConfig<br/>5% of claims"] --> alias
  alias & alb -- errors --> cw{{"⑦ CloudWatch alarm<br/>3 failures in a minute"}}
  cw -- roll back --> cd & ecs & asg & ac
  cw -. history .-> ai["⑧ AI teammate<br/>recommends only"]
  eb -- own health checks --> eb
```

**Separate paths:** each runtime has its own deployment service and its own traffic. The function and the prompt share one alarm, because they share one function.

## 4. Services

| Service | Job here | What it stops | The one setting | Role |
|---|---|---|---|---|
| AWS CodeDeploy | moves the Lambda alias, 10% first | a function release reaching everyone at once | automatic rollback on alarm | taught |
| AWS Lambda | runs the estimate; the alias splits traffic | callers tied to one version | an alias with weighted versions | taught |
| Amazon ECS | runs new tasks beside old ones and shifts the traffic itself | a container release with no way back | deployment strategy `CANARY` | taught |
| EC2 Image Builder | builds and tests the server image | servers that differ | a test that makes a real estimate | taught |
| EC2 Auto Scaling | replaces servers in batches | all servers replaced before anyone knows | checkpoint at 25% + alarm + auto rollback | taught |
| AWS Elastic Beanstalk | runs a canary for a team with no pipeline | all-at-once releases on Beanstalk | `TrafficSplitting`, 10%, 5 minutes | taught |
| AWS AppConfig | ships the prompt and the model as a flag | a prompt change with no release control | variant rule + alarm monitor | taught |
| Amazon CloudWatch | the judge | a release that is healthy and wrong | sum of errors ≥ 3 in 1 minute | reused |
| Elastic Load Balancing | splits and counts requests | a split nobody can measure | two target groups | reused |
| Amazon Bedrock | writes the summary and the advice | an alert nobody understands | no deploy permission | AI |

## 5. The decision: canary, linear or all at once

| | Canary | Linear | All at once |
|---|---|---|---|
| Who sees a bad release | one small group | more people at every step | everyone |
| Time to finish | one wait, then done | longest | shortest |
| Needs | enough traffic in the small group | the same, plus patience | a fast way back |
| Use it for | customer-facing releases | risky changes you want to watch grow | internal tools, or a fix during an outage |

Halcyon uses canary for everything customers touch.

## 6. Design rules

- **Judge by customer errors, not by the health check.** 2.0.0 passed every health check in this lab.
- **AppConfig rolls back on `ALARM` or `INSUFFICIENT_DATA`**, during the deployment and the bake. Treat missing data as good, or a quiet night rolls back a good prompt. ([Monitoring deployments](https://docs.aws.amazon.com/appconfig/latest/userguide/monitoring-deployments.html))
- **ECS canary needs two target groups, a production listener rule and an infrastructure role.** ([Canary deployments](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/canary-deployment.html))
- **Instance refresh can't roll back when the group uses `$Latest`, `$Default` or a Systems Manager alias for the image.** Use a numbered launch template version. ([Undo changes with a rollback](https://docs.aws.amazon.com/autoscaling/ec2/userguide/instance-refresh-rollback.html))
- **Checkpoints are percentages of the group.** ([Checkpoints](https://docs.aws.amazon.com/autoscaling/ec2/userguide/asg-adding-checkpoints-instance-refresh.html))
- **Beanstalk traffic splitting needs an Application Load Balancer** and evaluates for 3 to 600 minutes. ([Deployment policies](https://docs.aws.amazon.com/elasticbeanstalk/latest/dg/using-features.rolling-version-deploy.html))
- **CodeDeploy has ready-made Lambda canaries of 5, 10, 15 and 30 minutes;** this lab uses its own, 3 minutes, to keep the video short. ([Deployment configurations](https://docs.aws.amazon.com/codedeploy/latest/userguide/deployment-configurations.html))
- **Seen in the lab: load balancer metrics arrive a minute or two late.** The 3-minute container canary only just caught the bad release. Use 10 minutes in production.
- **Seen in the lab: an alarm stays in `ALARM` after the errors stop** (9 minutes for containers). The next release has to wait.
- **Seen in the lab: Beanstalk took 12 minutes to roll back with a 5-minute evaluation time.** And with one server as the minimum, the switch to the good release dropped requests.

## 7. The AI features

- **AI as the workload:** the prompt and the model are configuration, released to 5% of claims and rolled back by the same alarm (exhibits I, J).
- **AI as the teammate:** `advise` gives a verdict in code from the alarm history, then asks a model for two sentences. The model call returned `ThrottlingException` (the test account's Bedrock quota is 0), so only the code verdict is shown (exhibit K).

## 8. The stress test

A broken prompt is released to half of all claims: its placeholders were lost in an edit. No code changed, so no code pipeline would notice. **Result (J):** 205 of 1,112 requests failed, the alarm fired, AppConfig rolled back by itself, and the split returned to 947 and 53 of 1,000.

## 9. Build phases and results (2026-12-25, us-east-1)

| Phase | Build | Exhibit | What happened |
|---|---|---|---|
| 1 | release 1.0.0 everywhere, three alarms, the golden image | | golden image `AVAILABLE` after 11:05, its test workflow included |
| 2 | Lambda, bad | A | alarm at about 2 minutes, CodeDeploy `Stopped`, rollback `Succeeded`; 24 of 429 requests reached version 2, 6 failed |
| 2 | Lambda, fix | B | 10% for 3 minutes, no failures, then 100% |
| 2 | Containers, bad | C | alarm at 3:08 on the watch, `ROLLBACK_SUCCESSFUL`; 148 of 2,005 requests reached 2.0.0, 44 failed |
| 2 | Containers, fix | D | `SUCCESSFUL` in 6:56, no failures |
| 2 | Servers, bad | E | one of four servers on 2.0.0, alarm at 3:35, `RollbackSuccessful` by 9:15; 708 of 4,679 requests reached 2.0.0, 243 failed |
| 2 | Servers, fix | F | 25% for 3 minutes, no failures, then one server at a time; 100% on 2.0.1 at 9:46 |
| 2 | Beanstalk, bad | G | rolled back 12 minutes after the shift (evaluation time 5) |
| 2 | Beanstalk, fix | H | 100%; 65 of 241 requests in one reading failed at the load balancer while it switched servers |
| 3 | new prompt, 5% | I | 947 on v1, 53 on v2, of 1,000; the same claim always gets the same prompt |
| 3 | broken prompt | J | alarm, `ROLLED_BACK`, the split back to 947 and 53 |
| 4 | AI teammate | K | code verdict "roll back"; model throttled |

The console view of the same run is in the lab's `guide/img/`.

## 10. The lab

`labs/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.03-canary-deployments/`: `terraform/` (78 resources, one file per runtime), `app/` (one estimate service, tests), `scripts/lab.py` (releases, measurement, history, clean-up), `guide/click-through.md` with the Terraform run and the console path. No paid gates, but it runs servers and load balancers: tear it down the same day.

## 11. Still to decide or check

- **Honest limit:** a canary finds only what its share of customers triggers. A fault that hits one claim in a thousand can pass.
- Database changes aren't covered: both versions must work with the same schema during a canary.
- Prices: check before quoting.

## 12. Sources

The links in section 6, plus [Blue/green and canary on ECS](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/deployment-type-bluegreen.html).
