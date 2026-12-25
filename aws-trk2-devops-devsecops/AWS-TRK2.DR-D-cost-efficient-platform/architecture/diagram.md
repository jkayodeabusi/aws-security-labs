# Architecture · AWS-TRK2.DR-D

```mermaid
flowchart LR
  team(["A team asks for a service"]) -- "① owner, budget, runtime" --> gate{"Golden path<br/>Terraform module"}
  gate -- "something's missing" --> no["Refused"]
  gate --> lam["Lambda on Arm<br/>bursts"]
  gate --> far["Fargate Spot on Arm<br/>② sleeps at night"]
  app["Claims assistant"] -- "③ only the chapters it needs" --> prof["Inference profile<br/>Team = claims"] --> bed["Amazon Bedrock"]
  lam & far & bed --> bill["The bill, with tags"]
  bill --> bud["④ AWS Budgets<br/>80%, 100%, forecast"] --> sns["SNS topic"] --> cfo(["CFO and the team"])
  bill --> ano["Cost Anomaly Detection"] --> sns
  quota["Service Quotas<br/>alarm at 80%"] --> sns
  model["⑤ Cost model"] -. "same dollars?" .-> calc["AWS Pricing Calculator"]
  opt["⑥ Compute Optimizer<br/>Cost Optimization Hub"] -. "real use" .-> model
```
