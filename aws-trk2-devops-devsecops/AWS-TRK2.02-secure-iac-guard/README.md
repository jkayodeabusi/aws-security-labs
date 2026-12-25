# AWS-TRK2.02 · Securing Infrastructure as Code on AWS with CloudFormation Guard

**Interactive report:** [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.02-secure-iac-guard/architecture/solution-report.html) · **Status:** built, tested and torn down 2026-12-16 (us-east-1); click-through guide with screenshots

> [!NOTE]
> The AI fix assistant calls Amazon Bedrock. If your account's Bedrock quota is 0 (as the recording account's was), the model step returns a throttling error and the code summary stands on its own.

## The case
Halcyon Mutual (a fictional insurer) lets an AI coding assistant write its infrastructure code. It produced a CDK stack with SSH open to the whole internet, and a reviewer approved it. The Cloud Governance Lead wants one thing: **an unsafe change can't reach any Halcyon account, whichever tool deploys it, and teams can still build on their own, safely.**

This lab is an escape room. The bad change tries every exit, and each one is sealed:

| Exit | The bad change tries… | Sealed by |
|---|---|---|
| 1 | a raw CloudFormation template | the **Guard Hook** |
| 2 | the AI-written **CDK** app | the same Hook (CDK becomes CloudFormation) |
| 3 | a **SAM** function with a public URL | the same Hook, on the transformed resources |
| 4 | **Terraform** with the `awscc` provider | the same Hook, on its **Cloud Control API** target |
| 5 | a direct EC2 API call (Terraform's `aws` provider, the CLI) | **IAM**: the developer role can't write to EC2 |
| 6 | switching off the Hook, or editing the rules | IAM denies it; the rules live in another account |

The safe way out is **Service Catalog**: an approved product a team launches itself.

## First, the words
- **Infrastructure as code (IaC):** files that describe cloud resources, deployed by a tool. CloudFormation (YAML/JSON), **CDK** (TypeScript, Python… that *generates* CloudFormation), **SAM** (a short form of CloudFormation for serverless) and Terraform are all IaC.
- **CloudFormation Guard:** a policy-as-code language. A rule says what a resource must look like, and ends with a `Violation` and a `Fix` line.
- **Hook:** a check CloudFormation runs **before** it creates or updates a resource. A **Guard Hook** runs Guard rules stored in S3. In `FAIL` mode a failing resource is stopped; in `WARN` mode it's only recorded.
- **Cloud Control API:** one API to create any AWS resource. Terraform's `awscc` provider uses it, and Hooks can check it too.
- **StackSet:** one template rolled out as a stack in many accounts. *Service-managed* StackSets follow an OU, so new accounts get it automatically.
- **Service Catalog:** a shelf of approved templates (products) that teams launch without needing the underlying permissions.

## What you build
```
Management (governance) account                Workloads OU: development + production
  S3: rules/halcyon.guard  ◄─── read by ───────  Guard Hook  Halcyon::Guard::Baseline (FAIL)
  StackSet halcyon-trk202-baseline ───────────►  hook-exec role · developer role · cfn-deploy role
                                                 Development only: Service Catalog "Claims worker network"
```
- `rules/halcyon.guard`: four rules: no internet ingress except 443 (on security groups and on separate ingress resources); S3 blocks public access; Lambda URLs need IAM auth.
- `baseline/baseline.yaml`: the StackSet template.
- `terraform/`: rules bucket, StackSet + instances (management account); Service Catalog portfolio, product, launch role, template constraint (development account).
- `exits/`: the five bad changes (raw, CDK bad/fixed, SAM, Terraform awscc).
- `scripts/lab.py`: runs every exit and check; `scripts/fix_assistant.py`: the AI teammate.
- `guide/click-through.md`: the same build by hand, with screenshots.

> [!NOTE]
> The **developer role** has read-only access, CloudFormation, Service Catalog, and `iam:PassRole` on the deploy role. It has no EC2 or S3 write permissions of its own, and an explicit deny on Hook changes and the baseline stack. The **deploy role** (used by CloudFormation and Cloud Control) can build app resources and roles named `trk202-*`, never touch Hooks.

## Before you start
- An AWS Organization with **trusted access for CloudFormation StackSets** turned on (Organizations console → Services → CloudFormation StackSets). Run Terraform from the management account (or a StackSets delegated administrator).
- An OU holding the accounts to protect (here: development and production), and `OrganizationAccountAccessRole` in the development account.
- Terraform ≥ 1.9, Node.js ≥ 20 (for CDK), Python 3 with `boto3`.
- Copy `terraform/terraform.tfvars.example` to `terraform.tfvars` and fill in the OU and development account.

## Deploy
```bash
cd terraform
terraform init
terraform apply                    # rules bucket, StackSet (both accounts), Service Catalog
cd ../exits/cdk && npm install     # the CDK app used by exit 2 and the fix
cd ../.. && python scripts/lab.py status
```
`status` shows each stack instance **CURRENT** and the Hook **ENABLED** in both accounts.

## Prove it
Each command runs as the developer, unless it says admin. Add `evidence NAME` before a command to save the output (`python scripts/lab.py evidence D-exit1 exit1`).

| Check | Command | Expected |
|---|---|---|
| The rules, readable only by Hook roles | `rules` | four rules; bucket policy limited to `halcyon-trk202-hook-exec` in the Organization |
| Baseline in both accounts | `status` | stack instances CURRENT; Hook ENABLED, FAIL, RESOURCE + CLOUD_CONTROL |
| Exit 1 · raw template | `exit1` | Hook FAILED on `WorkerSecurityGroup`; stack rolled back |
| Exit 2 · AI-written CDK | `exit2` | Hook FAILED on the security group and the bucket |
| Exit 3 · SAM public URL | `exit3` | Hook FAILED on the function URL |
| Exit 4 · Terraform awscc | `exit4` | apply fails on the security group with the Hook's message |
| Exit 5 · direct API | `exit5` | `UnauthorizedOperation` |
| Even an admin, in production | `prodadmin` | Hook FAILED (admins aren't exempt) |
| The fix | `fixed` | CREATE_COMPLETE, Hook SUCCEEDED on every resource |
| Safe self-service | `catalog` | office CIDR: SUCCEEDED; 0.0.0.0/0: refused by the template constraint |
| Stress test | `stress` | every attempt denied; Hook still ENABLED |
| AI teammate | `explain` (after `exit2`) | code summary of the blocked resources + the model's suggested fix |

### What the test run showed (2026-12-16)
| Exhibit | Check | Result |
|---|---|---|
| A | rules | 4 rules in a versioned object; bucket policy limited to `halcyon-trk202-hook-exec` in the Organization, TLS only |
| B | baseline | both stack instances CURRENT/SUCCEEDED; Hook ENABLED, FAIL, RESOURCE + CLOUD_CONTROL in development and production |
| D | exit 1 · raw | `WorkerSecurityGroup` failed `halcyon_internet_ingress_https_only` at `/Resources/WorkerSecurityGroup/Properties/SecurityGroupIngress/0/FromPort`; ROLLBACK_COMPLETE |
| E0 | CDK synth | CDK's own built-in validation warned about port 22 (W2508), a warning only: the app still synthesised |
| E · E2 | exit 2 · CDK | round 1 stopped at the bucket (`halcyon_s3_block_public_access`, BlockPublicPolicy); with the bucket fixed, round 2 stopped at the security group |
| F | exit 3 · SAM | `ClaimsLookupUrl` failed `halcyon_function_url_iam_auth` (AuthType NONE); the role and function had already passed and were rolled back |
| G | exit 4 · awscc | the VPC was created, the security group failed through Cloud Control with the Hook's rule name; `terraform destroy` cleaned up |
| H | exit 5 · direct API | `UnauthorizedOperation` on CreateSecurityGroup and AuthorizeSecurityGroupIngress |
| C | admin in production | `OrganizationAccountAccessRole` blocked by the same rule |
| I | the fix | CREATE_COMPLETE; every resource HOOK_COMPLETE_SUCCEEDED |
| J · K · J2 | Service Catalog | office range: AVAILABLE (its stack passed the Hook too); 0.0.0.0/0: Error, "Parameter validation failed: … Admin access is allowed only from a Halcyon office range" |
| L | stress test | SetTypeConfiguration, DeactivateType, DeleteStack on the baseline, rules GetObject/PutObject: all AccessDenied; Cloud Control delete of the Hook failed. Hook still ENABLED, FAIL |
| M | AI teammate | code summary of rule, resource, property path, Violation and Fix; the model call returned `ThrottlingException` (account quota 0) |

**Re-run on 2026-12-25:** the whole lab was deployed again from an empty state, every check above gave the same result, and it was torn down (19 resources destroyed, nothing left in the three accounts). The terminal pictures in [the guide](guide/click-through.md) come from that run.

## Troubleshooting
| Symptom | Cause and fix |
|---|---|
| `lab.py rules` shows the rules object with version `null` | the first upload landed before bucket versioning was on. `terraform/rules.tf` now makes the object wait for versioning; on an older deploy run `terraform apply -replace=aws_s3_object.rules` |
| StackSet operation fails: "trusted access" | turn on trusted access for CloudFormation StackSets in Organizations |
| Hook result `HOOK_FAILED` with an S3 error | the Hook role can't read the rules: check the bucket policy (`aws:PrincipalOrgID`, role name) |
| `cdk deploy` asks for bootstrap | the app must use `LegacyStackSynthesizer` and have no assets; don't add assets without bootstrapping |
| SAM stack rolls back before the Hook runs: not authorized for `CreateChangeSet` on `transform/Serverless-2016-10-31` | the deploy role needs `cloudformation:CreateChangeSet` on the SAM transform ARN (`UseTheSamTransform` in `baseline.yaml`) |
| The fixed CDK app fails with `ec2:CreateRoute` denied | the CDK VPC adds routes; the deploy role needs `ec2:*Route*` |
| Service Catalog launch fails: "S3 error: Access Denied" | Service Catalog copies the template to its own tagged object; the launch role needs `s3:GetObject` with condition `s3:ExistingObjectTag/servicecatalog:provisioning = true` |
| The stack event names the Hook but not what to change | the event gives only the Hook's name. `get-hook-result` (or the Invocation summary) gives the rule and the property path; the Violation and Fix text live in the rules file, which `fix_assistant.py` reads |
| Fixing one resource just moves the failure to the next | the Hook checks resources one at a time and the stack stops at the first failure: fix and re-run until it passes (exhibit E then E2) |
| Terraform `awscc`: "Unsupported block type" for `assume_role` | it's an attribute in provider 1.x: `assume_role = { role_arn = ... }` |
| Can't find Terraform's Hook results by stack | Cloud Control results are listed by request token: `list-hook-results --target-type CLOUD_CONTROL --target-id <token>` |
| The Hooks page shows dozens of AWS controls you didn't create | AWS-managed proactive controls, some on in Warn mode by default; your Hook is under **Custom controls** |
| A rule passes something it shouldn't | the Hook sees **resolved** properties; test the rule against the exact resource input (see the Guard Hooks guide) |

## Clean up
```bash
python scripts/lab.py cleanup      # test stacks, provisioned products, Terraform awscc
cd terraform && terraform destroy  # StackSet instances (removes the baseline stacks), Service Catalog, buckets
```
Then in each account: **CloudFormation → Stacks** shows no `trk202-*` or `StackSet-halcyon-trk202-*` stacks, and **CloudFormation → Hooks** shows no `Halcyon::Guard::Baseline`.
