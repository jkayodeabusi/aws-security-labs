# What this lab costs

Prices change, so check the pricing pages before you run it. What matters is **what bills while it's idle**.

| Resource | Bills | Notes |
|---|---|---|
| Amazon EKS cluster and its 2 nodes | **per hour** | behind `enable_eks`, off by default ([pricing](https://aws.amazon.com/eks/pricing/)) |
| AWS Secrets Manager | per secret per month | one secret |
| Amazon ECR, Amazon S3 | per GB stored | some small images and zips |
| CodeBuild | per build minute | each release is 1 to 3 minutes |
| CodePipeline (V2) | per action minute | after a free amount each month |
| CodeArtifact | per GB and per request | small ([pricing](https://aws.amazon.com/codeartifact/pricing/)) |
| AWS Signer for Lambda and containers | no extra charge that we found | check before quoting |
| Amazon Inspector SBOM scan API | check before quoting | a few scans |
| Lambda | per use | nothing while idle |

**Cost gate:** `enable_eks` is `false` by default. Everything except `cluster`, `policy`, `stranger`, `deploy` and `revoke`'s last step works without it.

**Tear down the same day:** `python scripts/lab.py cleanup`, then `terraform destroy`.

**In production, not here:** private subnets and a private Kubernetes API, three nodes or more, a second copy of the signature checker, and Amazon Inspector's continuous scanning of the registry. They cost more, and they aren't what this lab teaches.
