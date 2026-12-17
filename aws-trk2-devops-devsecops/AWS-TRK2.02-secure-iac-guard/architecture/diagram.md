# Architecture · AWS-TRK2.02

The interactive version, with official AWS icons, phases and the test results: [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.02-secure-iac-guard/architecture/solution-report.html).

```mermaid
flowchart LR
  subgraph mgmt["Governance (management) account · us-east-1"]
    rules["① Guard rules<br/>S3: halcyon.guard"]
    ss["② StackSet: halcyon-trk202-baseline<br/>service-managed, auto-deploy"]
  end
  subgraph dev["Development account (workloads OU)"]
    hook["③ Guard Hook<br/>RESOURCE + CLOUD_CONTROL · FAIL"]
    devrole["developer role<br/>no EC2 writes · no Hook changes"]
    cfnrole["CloudFormation deploy role"]
    cfn["CloudFormation<br/>raw · CDK · SAM"]
    cc["Cloud Control API<br/>Terraform awscc"]
    sc["⑤ Service Catalog<br/>Claims worker network"]
    ai["⑥ fix assistant<br/>Hook result → model"]
  end
  subgraph prod["Production account (workloads OU)"]
    hookP["③ Guard Hook (same baseline)"]
  end
  ss --> hook
  ss --> hookP
  hook -. "reads rules" .-> rules
  hookP -. "reads rules" .-> rules
  devrole --> cfn
  devrole --> cc
  devrole -- "④ direct EC2 call: denied" --x ec2["EC2 API"]
  cfn -- "PassRole" --> cfnrole
  cfn --> hook
  cc --> hook
  devrole --> sc --> cfn
  hook --> ai
```

**Separate paths:** the rules bucket is only written by the governance account. Member accounts read it through the Hook's execution role.

The full write-up, with the exits, design rules and every exhibit: [solution-report.md](solution-report.md).
