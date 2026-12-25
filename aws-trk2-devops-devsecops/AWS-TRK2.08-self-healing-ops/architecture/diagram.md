# Architecture · AWS-TRK2.08

```mermaid
flowchart LR
  someone["Someone opens port 22"] --> sg["Production security group"]
  sg -- "① API call, seconds" --> ct["CloudTrail"] --> eb["EventBridge rule"] --> close["Runbook: close-door"]
  sg -. "② state, minutes" .-> cfg["AWS Config rule"] -.-> close
  close -- closes it --> sg
  close -- "who, what, when" --> oc["OpsCenter"]
  alerts["300 alerts"] --> q["SQS"] --> pipe["③ EventBridge Pipes<br/>high and critical only"] --> fn["Lambda<br/>one item per cause"] --> oc
  setting["Parameter Store<br/>database address"] --> lookup["Claims lookup"] --> alarm["CloudWatch alarm"] --> sns["SNS · User Notifications"]
  alarm -.-> agent["④ AWS Ops Agent<br/>reads, never changes"]
  agent -. proposes .-> person(["⑤ On-call engineer"])
  person -- approves --> restore["Runbook: restore-setting"] --> setting
  pm["⑥ Patch Manager"] --> srv["2 servers<br/>no inbound rules, no keys"]
  lic["License Manager<br/>2 of 2"] --> srv
  health["AWS Health"] --> sns
```
