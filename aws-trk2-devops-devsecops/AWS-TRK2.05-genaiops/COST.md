# What this lab costs

Prices change, so check the pricing pages before you run it. What matters is **what bills while it's idle**.

| Resource | Bills | Notes |
|---|---|---|
| SageMaker endpoint (ml.c5.xlarge) | **per hour, busy or not** | only with `enable_sagemaker_endpoint = true` and `lab.py model host` ([pricing](https://aws.amazon.com/sagemaker/ai/pricing/)) |
| AgentCore Runtime, Code Interpreter, Browser | per second of CPU and memory in use | nothing while nobody asks ([pricing](https://aws.amazon.com/bedrock/agentcore/pricing/)) |
| AgentCore Memory | per event and per stored record | a handful of events |
| Amazon Bedrock models | per token | the agent when the endpoint is off, and the judge ([pricing](https://aws.amazon.com/bedrock/pricing/)) |
| Bedrock Prompt Management | no extra charge that we found | you pay for the model |
| Bedrock Flows | per 1,000 node transitions | two runs |
| CodeBuild | per build minute | the model build uses a large machine for 2 to 3 minutes |
| CodePipeline (V2) | per action minute | after a free amount each month |
| Amazon S3, Amazon ECR | per GB stored | the model files are about 2.5 GB |
| Lambda, CloudWatch Logs | per use | small |

**Cost gate:** `enable_sagemaker_endpoint` is `false` by default. With it off, nothing in this lab bills by the hour.

**Which is cheaper, your own endpoint or Bedrock?** The endpoint costs the same whether it answers one claim or a million, so it needs steady traffic to win. For a few claims a day, pay per token.

**Tear down the same day:** `python scripts/lab.py cleanup`, then `terraform destroy`.

**In production, not here:** two or more endpoint instances, the agent inside your VPC, more golden claims, and a second approver for models.
