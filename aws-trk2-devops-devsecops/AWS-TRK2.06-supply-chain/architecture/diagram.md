# Architecture · AWS-TRK2.06

```mermaid
flowchart LR
  pypi["Public PyPI"] --> ca["① CodeArtifact<br/>origin controls"]
  dev(["Developer"]) -- commit --> s3["Source"] --> gate["② Gate (can't sign)<br/>secrets · SBOM · who may sign"]
  ca --> gate
  gate -- parts list --> insp["Amazon Inspector"]
  gate -. advises .-> ai["Model on Bedrock"]
  gate -- passed --> build["③ Build and sign<br/>the only role that can sign"]
  ca --> build
  build -- push --> ecr["Amazon ECR<br/>managed signing"]
  signer["AWS Signer<br/>two profiles"] --> ecr
  build -- signed zip --> fn["④ AWS Lambda<br/>refuses unsigned code"]
  ecr --> adm["⑤ Amazon EKS admission<br/>our registry? our signature?"] --> pod["Claims service"]
  signer -. revoked? .-> adm
  sm["⑥ Secrets Manager"] -- when it runs --> fn
```
