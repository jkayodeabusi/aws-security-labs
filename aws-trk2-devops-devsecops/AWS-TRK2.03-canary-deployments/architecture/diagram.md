# Architecture · AWS-TRK2.03

The interactive version, with official AWS icons, phases and the test results: [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.03-canary-deployments/architecture/solution-report.html).

```mermaid
flowchart LR
  team["Release team<br/>2.0.0 (bad) · 2.0.1 (fix)"]
  cust["Customers"]
  subgraph fn["Lambda"]
    cd["① CodeDeploy<br/>10% for 3 min"]
    alias["alias: live<br/>v1 90% · v2 10%"]
  end
  subgraph ctr["Containers"]
    ecs["② Amazon ECS<br/>strategy CANARY"]
    tg["listener rule<br/>blue 90% · green 10%"]
  end
  subgraph srv["Servers"]
    ib["③ EC2 Image Builder<br/>golden image"]
    asg["Auto Scaling<br/>instance refresh, 1 of 4"]
  end
  subgraph ebx["Elastic Beanstalk"]
    eb["④ traffic splitting<br/>10% for 5 min"]
  end
  ac["⑤ AppConfig<br/>prompt + model, 5% of claims"]
  cw{{"⑥ CloudWatch alarms<br/>3 failures in a minute"}}
  ai["⑦ AI teammate<br/>recommends only"]

  team --> cd --> alias
  team --> ecs --> tg
  team --> ib --> asg
  team --> eb
  team --> ac --> alias
  cust --> alias & tg & asg & eb
  alias & tg & asg -- errors --> cw
  cw -- stop and roll back --> cd & ecs & asg & ac
  cw --> ai
  eb -- its own health checks --> eb
```
