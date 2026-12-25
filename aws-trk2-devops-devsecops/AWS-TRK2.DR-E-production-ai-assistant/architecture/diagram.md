# Architecture · AWS-TRK2.DR-E

```mermaid
flowchart LR
  c(["Customer"]) --> alb["Application Load Balancer"]
  subgraph demo["Minimal: public subnet"]
    m["1 task<br/>everything in one prompt"]
  end
  subgraph priv["Full: private subnets in 2 zones, no route to the internet"]
    app["① Assistant, 2 tasks"]
    big["Large model"]
    small["Small model<br/>only when the large one fails"]
  end
  alb -- "port 80" --> m
  alb -- "port 81" --> app
  app -- "② check the question" --> g["Bedrock Guardrails"]
  app -- "③ asked before, same policy terms?" --> v["S3 Vectors<br/>semantic cache"]
  app -- "④ this customer's terms, two chapters" --> big
  big -. "no answer" .-> small
  app -- "⑤ check the answer" --> g
  app -- "⑥ steps and times, never the words" --> l["CloudWatch Logs"]
  fis["Fault Injection Service"] -. "stops a task" .-> app
```

The arrows from the private subnets to AWS services go through VPC endpoints. The one for Bedrock allows a single action on a single guardrail.
