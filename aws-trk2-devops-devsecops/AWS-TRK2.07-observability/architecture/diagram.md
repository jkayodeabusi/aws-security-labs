# Architecture · AWS-TRK2.07

```mermaid
flowchart LR
  adj(["Claims adjuster<br/>real browser"]) --> api["① API Gateway<br/>the trace starts here"]
  can["⑤ Synthetics canary<br/>asks every 2 minutes"] --> api
  api --> alb["Load balancer"] --> app["② Assistant<br/>Fargate"]
  app --> ret["③ Retrieval<br/>Lambda"] --> ddb[("DynamoDB")]
  app --> tool["Tool<br/>Lambda"] --> ddb
  app --> model["④ Model server<br/>same task"]
  ssm["Parameter Store<br/>the injected delay"] -.-> ret
  api -.-> xray["X-Ray<br/>one trace for each question"]
  app -.-> xray
  ret -.-> xray
  app -.-> sig["Application Signals<br/>95% within 6 s"]
  app -.-> logs["CloudWatch Logs"]
  ret -.-> logs
  model -.-> prom["Managed Prometheus"]
  adj -.-> rum["CloudWatch RUM"]
  can --> alarm["Alarm: promise broken"] -.-> agent["⑥ AWS Ops Agent<br/>reads, never changes"]
```
