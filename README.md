# AWS Security Labs

Hands-on labs for the **SecureTechWithJKA** AWS series. There are two tracks. Every episode solves one real business problem at a fictional company (most at the insurer *Halcyon Mutual*; some at other fictional companies, such as *HailWatch* and *ObttivityAI*), with AI and architecture built in. Every lab stands on its own. Each lab rebuilds the episode's solution in your own account with **Terraform**, and adds a **console click-through** that reaches the same end state.

> ⚠️ **These labs create billable resources.** Read each lab's `COST.md`, set a budget alert, and run the teardown when you're done. Optional and costly parts sit behind `enable_*` switches that default to off. Switches that affect a whole account or region are marked ⚠️.

## Track 1 · Networking and Security
🔜 **Coming soon** means the episode is planned and named. Its lab, report and video are published here when it's finished.

| ID | Episode | Lab | Report | Status |
|---|---|---|---|---|
| AWS-TRK1.01 | [Securing an AWS Bedrock AI Workload Without Public Internet](aws-trk1-network-security/AWS-TRK1.01-bedrock-private-access/) | Terraform + console guide | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.01-bedrock-private-access/architecture/solution-report.html) | Test-deployed 2026-12-13 (network checks pass; Bedrock answers not shown: test account quota 0); torn down |
| AWS-TRK1.02 | [Connecting AWS Accounts and Regions Securely](aws-trk1-network-security/AWS-TRK1.02-multi-account-networking/) | Terraform + console guide | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.02-multi-account-networking/architecture/solution-report.html) | Test-deployed 2026-12-14 (Ops Agent preview not run; all modes pass: default 11/11, black hole 11/11, Cloud WAN 12/12, stress test 14/14, Dry Run, Flow Monitor 11/11 with flows captured); torn down |
| AWS-TRK1.03 | [AWS Hybrid Connectivity with Failover](aws-trk1-network-security/AWS-TRK1.03-hybrid-failover/) | Terraform + console guide (data centre simulated with strongSwan; Direct Connect as configuration) | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.03-hybrid-failover/architecture/solution-report.html) | Test-deployed 2026-12-14 (10/11; measured failover gap 46.1 s; Knowledge Base ingestion blocked by Bedrock quota); torn down |
| AWS-TRK1.04 | [Scaling an AWS AI App for a 40x Traffic Surge](aws-trk1-network-security/AWS-TRK1.04-global-traffic-surge/) | Terraform (two Regions) + console guide | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.04-global-traffic-surge/architecture/solution-report.html) | Test-deployed 2026-12-14 (8/8; Region failover Route 53 ≈50 s, Global Accelerator ≈60 s; the surge hit the account's Lambda concurrency limit); torn down |
| AWS-TRK1.DR-A | Designing a Mainframe Migration to AWS: Network, Residency and Cost | Design Room (architecture + solution report) | — | 🔜 Coming soon |
| AWS-TRK1.05 | [Protecting an AWS AI API from Bot Abuse and Data Exfiltration](aws-trk1-network-security/AWS-TRK1.05-ai-api-protection/) | Terraform + console guide (Shield Advanced never enabled) | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.05-ai-api-protection/architecture/solution-report.html) | Test-deployed 2026-12-14 (Door 1 8/8, Door 2 6/6, exhibits A–K); torn down |
| AWS-TRK1.06 | Securing Workforce Access to AWS After a Leaked Access Key | Terraform + click-through guide | — | 🔜 Coming soon |
| AWS-TRK1.07 | Securing an AWS Bedrock AI Agent Against Prompt Injection | Terraform + click-through guide | — | 🔜 Coming soon |
| AWS-TRK1.08 | Managing Encryption Keys on AWS: KMS, CloudHSM and Post-Quantum | Terraform + click-through guide | — | 🔜 Coming soon |
| AWS-TRK1.09 | Protecting AWS S3 Data from Ransomware with Immutable Backups | Terraform + click-through guide | — | 🔜 Coming soon |
| AWS-TRK1.DR-B | Threat Modelling a Zero Trust AWS Architecture for Users and AI Agents | Design Room (architecture + solution report) | — | 🔜 Coming soon |
| AWS-TRK1.10 | Detecting Credential Abuse Across AWS with GuardDuty and Security Lake | Terraform + click-through guide | — | 🔜 Coming soon |
| AWS-TRK1.11 | AWS Incident Response: Containment, Forensics and Recovery | Terraform + click-through guide | — | 🔜 Coming soon |
| AWS-TRK1.12 | Enforcing AWS Guardrails and Compliance with SCPs and Control Tower | Terraform + click-through guide | — | 🔜 Coming soon |
| AWS-TRK1.DR-C | Testing an AWS Security Reference Architecture Against a Full Breach | Design Room (architecture + solution report) | — | 🔜 Coming soon |

**About the AI parts:** the test account had a Bedrock quota of 0 on 2026-12-14, so model answers in the evidence are labelled stand-ins or quota errors. The network paths, quotas, filters and alarms around the model were all tested for real. In your account, with a normal quota, the same scripts call the model.

## Track 2 · DevOps and DevSecOps
| ID | Episode | Lab | Report | Status |
|---|---|---|---|---|
| AWS-TRK2.01 | [Building a Secure CI/CD Pipeline on AWS](aws-trk2-devops-devsecops/AWS-TRK2.01-secure-cicd-pipeline/) | Terraform + click-through guide with screenshots | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.01-secure-cicd-pipeline/architecture/solution-report.html) | Test-deployed 2026-12-25 (commit → tests → approval → production, across two accounts); torn down |
| AWS-TRK2.02 | [Securing Infrastructure as Code on AWS with CloudFormation Guard](aws-trk2-devops-devsecops/AWS-TRK2.02-secure-iac-guard/) | Terraform + CDK + click-through guide with screenshots | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.02-secure-iac-guard/architecture/solution-report.html) | Test-deployed 2026-12-16 (6 exits sealed, exhibits A–M); torn down |
| AWS-TRK2.03 | [Canary Deployments on AWS for EC2, Containers and Lambda](aws-trk2-devops-devsecops/AWS-TRK2.03-canary-deployments/) | Terraform + click-through guide with screenshots | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.03-canary-deployments/architecture/solution-report.html) | Test-deployed 2026-12-25 (three bad releases stopped by alarms and rolled back by themselves); torn down |
| AWS-TRK2.04 | [EKS vs ECS vs Lambda: Building a Secure AWS Application Platform](aws-trk2-devops-devsecops/AWS-TRK2.04-application-platform/) | Terraform + click-through guide with screenshots | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.04-application-platform/architecture/solution-report.html) | Test-deployed 2026-12-25 (the same app on EKS, ECS and Lambda); torn down |
| AWS-TRK2.05 | [GenAIOps on AWS: Versioning, Evaluating and Deploying Bedrock Agents](aws-trk2-devops-devsecops/AWS-TRK2.05-genaiops/) | Terraform + click-through guide with screenshots | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.05-genaiops/architecture/solution-report.html) | Test-deployed 2026-12-25 (a bad prompt stopped at 9 of 24, rollback in 217 s; judge model blocked by Bedrock quota); torn down |
| AWS-TRK2.DR-D | [Designing a Cost-Efficient AWS Delivery Platform for AI Apps](aws-trk2-devops-devsecops/AWS-TRK2.DR-D-cost-efficient-platform/) | Design Room: Terraform, cost model, five decision records, click-through guide with screenshots | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.DR-D-cost-efficient-platform/architecture/solution-report.html) | Test-deployed 2026-12-25 (cost model $4,001 → $717 a month, checked with the AWS Pricing Calculator); torn down |
| AWS-TRK2.06 | [Securing the AWS Software Supply Chain: Signing, Scanning and Secrets](aws-trk2-devops-devsecops/AWS-TRK2.06-supply-chain/) | Terraform + click-through guide with screenshots | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.06-supply-chain/architecture/solution-report.html) | Test-deployed 2026-12-25 (unsigned and revoked images refused); torn down |
| AWS-TRK2.07 | [Troubleshooting a Slow AI App on AWS with CloudWatch and X-Ray](aws-trk2-devops-devsecops/AWS-TRK2.07-observability/) | Terraform + click-through guide with screenshots | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.07-observability/architecture/solution-report.html) | Test-deployed 2026-12-25 (cause found in one trace, alarm after 2 min 51 s); torn down |
| AWS-TRK2.08 | [Self-Healing AWS Operations with Systems Manager and EventBridge](aws-trk2-devops-devsecops/AWS-TRK2.08-self-healing-ops/) | Terraform + click-through guide with screenshots | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.08-self-healing-ops/architecture/solution-report.html) | Test-deployed 2026-12-25 (open port closed in 7 s, 300 alerts → 2 items); torn down |
| AWS-TRK2.09 | [Testing AWS Disaster Recovery and RTO/RPO with Fault Injection Service](aws-trk2-devops-devsecops/AWS-TRK2.09-disaster-recovery/) | Terraform + click-through guide with screenshots | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.09-disaster-recovery/architecture/solution-report.html) | Test-deployed 2026-12-25 (a Region lost and back in 71 s, 0 claims lost; the paused copy missed its target); torn down |
| AWS-TRK2.DR-E | [Designing a Production AI Assistant on AWS: Cost, Latency and Safety](aws-trk2-devops-devsecops/AWS-TRK2.DR-E-production-ai-assistant/) | Design Room: Terraform, six decision records, click-through guide with screenshots | [interactive](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.DR-E-production-ai-assistant/architecture/solution-report.html) | Test-deployed 2026-12-25 (demo leaked in 7 of 12 attacks, full design in 0 of 12); torn down |

## Every lab has the same shape
```
AWS-TRKn.xx-<name>/
  README.md          the case, the services, deploy, prove it, before/after, break it, clean up
  console-guide.md   the same build by hand (labs 01-05)
  guide/             click-through.md + img/: the same build by hand, with a real screenshot for each step (new labs)
  COST.md            what it costs, and the switches that add cost
  terraform/         deploys exactly what the episode shows
  app/               any code the solution runs
  scripts/           verify.sh (prove it), teardown.sh, and the AI-teammate script
  architecture/      solution report (md + interactive html), diagram, decision record (ADR), threat notes
  data/              fictional sample data
```

## Viewing the reports
GitHub shows `.html` files as source code. The interactive reports are served by GitHub Pages from this repo (the root `.nojekyll` file makes Pages serve every file as it is). Use the **Report** links above, or open any `solution-report.html` from a local clone in your browser.

## Repository checks
`.github/workflows/terraform-checks.yml` runs on every push and pull request: `terraform fmt -check`, `terraform validate` for every lab, a Python compile check, and a scan that fails if a 12-digit AWS account ID is committed. Lab evidence (`evidence/`), state, plans, logs and `*.tfvars` are git-ignored, because they hold account-specific values.

## Before you run a lab
- Use a sandbox account, not production. Set an AWS Budgets alert first.
- Check your service quotas (Bedrock model access and tokens per day, Lambda concurrent executions). New accounts can start with low limits, and AWS-TRK1.04 shows what a limit of 10 does to a surge.
- Run each lab's `scripts/teardown.sh` the same day, and check the Billing console the next day.

## Licence
[MIT](LICENSE). Use, change and share the labs freely. You're responsible for what they cost in your own AWS account.
