# Architecture · AWS-TRK2.01

The interactive version, with official AWS icons, phases and the test results: [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.01-secure-cicd-pipeline/architecture/solution-report.html).

```mermaid
flowchart LR
  dev["Developer · git push"] --> gh["GitHub · your fork, demo branch"]
  subgraph tooling["Tooling account (recorded run: the management account) · us-east-1"]
    conn["① CodeConnections<br/>AWS Connector for GitHub"]
    cp["CodePipeline V2<br/>Source → Build → Staging → Approve → Production"]
    cb["② ③ CodeBuild<br/>tests + report"]
    ca["② CodeArtifact<br/>claims ← pypi-store ← PyPI"]
    kms["④ KMS key + S3 artifacts"]
    cdS["⑤ CodeDeploy → staging server"]
    ai["⑧ EventBridge → Lambda → Bedrock<br/>build explainer"]
  end
  subgraph prod["Production account · us-east-1"]
    role["⑦ pipeline-deploy role<br/>trusts only the pipeline"]
    cdP["CodeDeploy → production server"]
  end
  gh --> conn --> cp
  cp --> cb --> ca
  cb --> kms
  cp --> cdS
  cp -- "⑥ approval, then AssumeRole" --> role --> cdP
  cdP -. "reads artifact (KMS decrypt)" .-> kms
  cb -. "FAILED event" .-> ai
```

- **Solid lines:** one release, from push to production.
- **Dotted line to the explainer:** the failure path. The explainer can read build logs and call a model; it has no permission on the pipeline or on production.
- **The only line into the production account** goes through the `pipeline-deploy` role, which trusts one principal: the pipeline's role.
