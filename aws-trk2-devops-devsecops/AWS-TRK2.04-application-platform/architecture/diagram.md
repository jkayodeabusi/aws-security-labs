# Architecture · AWS-TRK2.04

```mermaid
flowchart LR
  pub["ECR public gallery"] -. first pull .-> ecr["① Amazon ECR<br/>cache · immutable tags · clean-up"]
  cb["CodeBuild"] --> ecr
  user["Customers"] --> alb["Load balancer"] --> claims["② claims API<br/>ECS on Fargate"]
  claims -- "http://rates:8000" --> rates["② rates<br/>ECS, no role"]
  claims -. one model .-> br["Amazon Bedrock"]
  s3in["③ S3: receipts/in"] --> fn["③ Lambda"] --> s3out["S3: receipts/out"]
  subgraph eks["④ Amazon EKS (cost gate)"]
    inf["model server<br/>service account: inference"]
    rep["service account: reports"]
  end
  inf -- "Pod Identity: models/ only" --> s3m[("S3: models/")]
  rep -. 403 .-x s3m
  partner["Partners"] --> exp["⑤ Express Mode<br/>HTTPS address"]
  ecr --> claims & rates & inf & exp
```
