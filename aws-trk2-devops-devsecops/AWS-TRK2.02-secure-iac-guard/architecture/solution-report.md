# AWS-TRK2.02 · Securing Infrastructure as Code on AWS with CloudFormation Guard: Guard Hooks, StackSets, CDK, SAM and Service Catalog

**Solution report** · status: built, tested and torn down 2026-12-16 (us-east-1) · results are real lab output (exhibits A–M, evidence files named below)

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | the Cloud Governance Lead. Inner shape: escape room. A bad template tries every exit, and each sealed exit is an exhibit |
| **The problem** | an AI coding assistant wrote infrastructure code that opens SSH (port 22) to the whole internet, and it nearly shipped. Reviews catch some of it; nothing *stops* it |
| **What must stay true** | an unsafe change can't reach any Halcyon account, whichever tool deploys it, and teams can still build on their own, safely |
| **Track and tags** | Track 2 · Block D (Ship It) · DevSecOps + AI |

---

## 1. The business scenario

Halcyon's claims team uses an AI coding assistant to write its infrastructure. Last week it produced a CDK stack for a claims worker with a security group that allowed SSH from `0.0.0.0/0`. The reviewer was looking at the application code and approved it. It was caught in the staging account by chance.

Teams at Halcyon deploy with three tools: some write CloudFormation (and SAM for serverless), some write CDK, and one team writes Terraform. The Cloud Governance Lead asks for one thing:

> An unsafe change can't reach any Halcyon account, whichever tool deploys it, and teams can still build on their own, safely.

The "bad template" is the escape artist. It tries every exit, one at a time.

## 2. The exits, and what seals each one

| Exit | How the bad change tries to get out | What seals it |
|---|---|---|
| 1 | A raw CloudFormation template, deployed with the CLI | **Guard Hook** (resource target): the stack fails before the security group is created |
| 2 | The AI-written **CDK** app, `cdk deploy` | the same Hook: CDK synthesises CloudFormation, so it goes through the same door |
| 3 | A **SAM** template with a public Lambda function URL (`AuthType: NONE`) | the same Hook, on the transformed `AWS::Lambda::Url` resource |
| 4 | **Terraform** with the `awscc` provider | the same Hook, on the **Cloud Control API** target |
| 5 | Terraform's `aws` provider, or the CLI, calling EC2 directly | **permissions**: the developer role can't write to EC2 at all; only CloudFormation's deploy role can |
| 6 | Switch off the Hook, or edit the rules | the developer role is denied changes to Hooks and to the baseline stack; the rules live in another account |

The safe way out is **Service Catalog**: a pre-approved product a team launches itself, with its parameters fenced in.

## 3. One change, step by step

1. **The rules.** The governance team writes four **Guard** rules (`rules/halcyon.guard`): no ingress from the internet except HTTPS (on security groups, and on separate ingress resources); S3 buckets block public access; Lambda function URLs require IAM auth. Every rule ends with a `Violation` and a `Fix` line, kept with the rule so the fix assistant can hand it to the developer.
2. **The baseline.** One **StackSet** (service-managed, auto-deploy on) rolls the baseline to every account in the workloads OU: the **Guard Hook**, its execution role, the developer role and the CloudFormation deploy role. A new account in the OU gets it automatically.
3. **The change.** A developer deploys through CloudFormation, CDK, SAM or Terraform `awscc`. The Hook reads the rules from the governance bucket and checks each resource **before it's created**. A failure stops the operation. The stack event names the Hook; the Hook result names the rule and the exact property path (for example `/Resources/WorkerSecurityGroup/Properties/SecurityGroupIngress/0/FromPort`).
4. **The direct route.** A call straight to EC2 is refused by IAM: the developer role has no EC2 write permissions. CloudFormation deploys with its own role, passed by the developer.
5. **Self-service.** A team launches **"Claims worker network"** from Service Catalog. The launch role does the work; a template constraint accepts only Halcyon's office ranges (`10.60.0.0/24`, `10.70.0.0/24`) as the admin CIDR. Anything else fails parameter validation and rolls back with nothing built. The stack it does build is checked by the Hook too.
6. **The AI teammate.** When the Hook blocks a change, a script reads the Hook result (rule, resource, property path), adds the rule's `Fix` line from the rules file, and asks a model to propose a corrected snippet. The developer redeploys; the Hook decides again.

## 4. Architecture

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

## 5. Services

| Service | Job here | What it stops | The one setting | Role |
|---|---|---|---|---|
| CloudFormation Guard | the rules, in a policy-as-code language | unsafe settings described in prose nobody enforces | each rule ends with `Violation` + `Fix` | taught |
| CloudFormation Guard Hook | runs the rules before each resource is created or updated | an unsafe resource reaching the account | `FailureMode: FAIL`; targets `RESOURCE` and `CLOUD_CONTROL` | taught |
| CloudFormation StackSets | rolls the baseline to every account in the OU | accounts with no Hook, or a different one | service-managed, auto-deployment on | taught |
| AWS CDK | the AI-written app and the fixed one | — (shows CDK goes through the same Hook) | deploys with `--role-arn` (the CloudFormation deploy role) | taught |
| AWS SAM | a serverless template with a function URL | — (shows the Hook sees the transformed resources) | `AuthType: AWS_IAM` | taught |
| Cloud Control API | the path the Terraform `awscc` provider uses | Terraform skipping the Hook | the Hook's `CLOUD_CONTROL` target | taught |
| IAM (developer + deploy roles) | developers deploy only through CloudFormation | direct EC2 calls around the Hook | developer role: `iam:PassRole` on the deploy role, no `ec2:*` writes | reused |
| Service Catalog | safe self-service products | teams building their own unsafe version | launch constraint (a role) + template constraint (CIDR fence) | taught |
| Amazon Bedrock | proposes a fix from the Hook's message | a red deployment nobody understands | the rule decides; the model only suggests | AI |
| Kiro / Amazon Q Developer | writes CDK and templates | — | their output goes through the same Hook | reused (named, not demonstrated) |
| AWS Control Tower | managed proactive controls as Hooks | — | an option next to custom Guard rules | reused (design note) |

## 6. Design rules (checked against AWS documentation)

- **A Guard Hook's `FailureMode` is `FAIL` or `WARN`.** Start new rules in `WARN`, then switch to `FAIL`. ([AWS::CloudFormation::GuardHook](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-cloudformation-guardhook.html))
- **Target `CLOUD_CONTROL` too,** or Terraform's `awscc` provider and other Cloud Control clients skip the Hook. ([Cloud Control API: CloudFormation Hooks](https://docs.aws.amazon.com/cloudcontrolapi/latest/userguide/security-hooks.html))
- **A Hook only sees what goes through CloudFormation or Cloud Control.** A direct EC2 API call never reaches it. Close that door with IAM, not with more rules.
- **The Hook alias can't start with `AWS`;** it's three parts, like `Halcyon::Guard::Baseline`. (GuardHook reference)
- **Rules are read from S3** (`RuleLocation`) by the Hook's execution role, so that role needs read access to the bucket, here across accounts. (GuardHook reference)
- **Service-managed StackSets need trusted access** with Organizations ([enable trusted access](https://docs.aws.amazon.com/AWSCloudFormation/latest/UserGuide/stacksets-orgs-enable-trusted-access.html)), add stacks to accounts that join the target OU later ([automatic deployments](https://docs.aws.amazon.com/AWSCloudFormation/latest/UserGuide/stacksets-orgs-manage-auto-deployment.html)), and don't deploy to the management account itself ([service-managed StackSets](https://docs.aws.amazon.com/AWSCloudFormation/latest/UserGuide/stacksets-orgs-associate-stackset-with-org.html)).
- **Seen in the lab: the Hook checks resources one at a time.** Resources that pass are created, and rolled back when a later one fails (exhibit F: the SAM role and function were created, then rolled back). Fixing one resource can simply move the failure to the next (exhibits E → E2).
- **Seen in the lab: what the developer is told.** The stack event says only which Hook failed; `get-hook-result` and the console's Invocation summary give the rule and the property path. The `Violation`/`Fix` text doesn't come back in the result, so the lab's fix assistant reads it from the rules file.
- **Managed proactive controls** (`AWS::ControlTower::Hook`, controls like `CT.EC2.PR.x`) can sit beside custom Guard rules; they're picked from the Control Catalog. ([Proactive controls as Hooks](https://docs.aws.amazon.com/cloudformation-cli/latest/hooks-userguide/proactive-controls-hooks.html))
- **Pricing:** no additional charge for managed hooks in the `AWS::*` namespace; custom hooks you author are charged per handler operation. Check before quoting whether that covers your Guard Hook. ([CloudFormation pricing](https://aws.amazon.com/cloudformation/pricing/))

## 7. The AI features

- **AI as the author:** the bad CDK stack was written by an AI coding assistant for this lab (labelled on screen). Kiro or Q Developer would be the same: the Hook doesn't care who wrote it.
- **AI as the teammate:** `scripts/fix_assistant.py` reads the Hook result (rule, resource, `Fix` line) with code, then asks Bedrock for a corrected snippet. **Result (M, M2):** the code summary gave the rule, the resource, the property path and the rule's Violation and Fix. The model call returned `ThrottlingException: Too many tokens per day` (the test account's Bedrock quota is 0): the standard callout applies, and the code summary stands on its own.
- **AI outside the pipeline, labelled honestly:** CDK's own synth step warned about port 22 (W2508, exhibit E0), but only as a warning; the app still synthesised. Advice at authoring time helps, and the Hook is what decides.

## 8. The stress test

The developer tries to get rid of the guard: deactivate the Hook, change its configuration, delete the baseline stack in their account, and read or overwrite the rules. Every attempt must be denied, and the Hook must still be `ENABLED` afterwards.

**Result (L):** `SetTypeConfiguration`, `DeactivateType`, `DeleteStack` on the baseline stack, and S3 `GetObject`/`PutObject` on the rules: all `AccessDenied`. Deleting the Hook through Cloud Control failed too. In the console, setting the Hook to Disabled answered *Failed to update status*. Afterwards: Hook `ENABLED`, `FAIL`; baseline stack unchanged.

## 9. Build phases

| Phase | Build | Deliverable | Exhibits |
|---|---|---|---|
| 1 · Rules | `halcyon.guard` in the governance bucket | rules any account can read, none can write | A rules object + bucket policy |
| 2 · Baseline | StackSet to the workloads OU | Hook + roles in development and production | B stack instances CURRENT, Hook enabled in both accounts |
| 3 · Exits | bad raw template, AI CDK, SAM URL, Terraform awscc, direct API, an admin in production | every exit sealed | D raw · E0 CDK synth warning · E/E2 CDK · F SAM · G awscc · H direct API denied · C admin in production blocked |
| 4 · The fix | the fixed CDK app | the safe version deploys | I CREATE_COMPLETE, Hook passed |
| 5 · Self-service | Service Catalog portfolio + product | a team launches safely | J launch succeeds · J2 its stack passed the Hook · K 0.0.0.0/0 refused |
| 6 · Stress test | the developer tries to remove the guard | the guard stays | L denied, Hook still enabled |
| 7 · AI teammate | fix assistant | a blocked change explained | M code summary (model: callout if throttled) |

### Results (2026-12-16, us-east-1)

| Exhibit | Evidence file | What happened |
|---|---|---|
| A | `A-rules.txt` | 4 rules in a versioned object; bucket policy: read only by `halcyon-trk202-hook-exec` roles in the Organization, TLS only |
| B | `B-baseline.txt` | both stack instances CURRENT / SUCCEEDED; Hook ENABLED, FAIL, RESOURCE + CLOUD_CONTROL in development and production |
| D | `D-exit1-raw.txt` | `WorkerSecurityGroup` HOOK_COMPLETE_FAILED, rule `halcyon_internet_ingress_https_only`, path `…/SecurityGroupIngress/0/FromPort`; stack ROLLBACK_COMPLETE |
| E0 | `E0-cdk-synth-warning.txt` | CDK's built-in validation warned W2508 (port 22) at synth; a warning only |
| E | `E-exit2-cdk.txt` | the AI-written CDK app stopped at `ClaimDocuments`: `halcyon_s3_block_public_access` (BlockPublicPolicy) |
| E2 | `E2-exit2-cdk-round2.txt` | with the bucket fixed, it stopped at the security group: `halcyon_internet_ingress_https_only` |
| F | `F-exit3-sam.txt` | `ClaimsLookupUrl` failed `halcyon_function_url_iam_auth` (AuthType NONE); the role and function had passed and were rolled back |
| G | `G-exit4-terraform-awscc.txt` | Terraform created the VPC; the security group failed through Cloud Control with the Hook's rule; `list-hook-results --target-type CLOUD_CONTROL` shows HOOK_COMPLETE_FAILED |
| H | `H-exit5-direct.txt` | `UnauthorizedOperation` on CreateSecurityGroup and AuthorizeSecurityGroupIngress |
| C | `C-prod-admin-blocked.txt` | an administrator (`OrganizationAccountAccessRole`) in production, blocked by the same rule |
| I | `I-fixed-deploys.txt` | the fixed CDK app: CREATE_COMPLETE, every resource HOOK_COMPLETE_SUCCEEDED |
| J · K | `J-K-catalog.txt` | office range: SUCCEEDED / AVAILABLE; `0.0.0.0/0`: Error, "Parameter validation failed: … Admin access is allowed only from a Halcyon office range" |
| J2 | `J2-catalog-stack-checked-by-hook.txt` | the Service Catalog stack passed the same Hook |
| L | `L-stress-test.txt` | every attempt to remove or weaken the guard denied; Hook still ENABLED, FAIL |
| M · M2 | `M-fix-assistant-round1.txt`, `M2-…round2.txt` | code summary per blocked resource; model throttled (quota 0) |

The console view of the same run is in the lab's `guide/img/` (11 redacted screenshots), including the Invocation summary with all ten blocks.

## 10. The lab

`labs/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.02-secure-iac-guard/`:
- `terraform/`: governance bucket + rules, the StackSet (management account), the Service Catalog portfolio and product (development account).
- `baseline/baseline.yaml`: the StackSet template (Hook, execution role, developer role, deploy role).
- `rules/halcyon.guard`: the four rules.
- `exits/`: the bad raw template, the AI-written CDK app (bad and fixed; `LegacyStackSynthesizer`, so no `cdk bootstrap`), the SAM template, the Terraform `awscc` config.
- `catalog/`: the Service Catalog product template.
- `scripts/lab.py`: every exit and check, with evidence; `scripts/fix_assistant.py`.
- `guide/click-through.md` + `img/`: the same build by hand, a screenshot per step.
- **No paid gates.** Cost: close to $0 (S3 requests, no compute). No EC2 instances: the exits create security groups and VPCs only, which are free. The test run was torn down the same day.

## 11. Still to decide or check

- ~~Guard input shape~~ **settled by the lab:** rules written against `Resources.*[ Type == ... ].Properties` worked in the real Hook (exhibits D–G).
- Whether a Guard Hook counts as "managed" for pricing (no charge) or "custom" (per operation). Volume here is tiny either way.
- **New on the Hooks page (seen 2026-12-16):** the console now lists AWS-managed *proactive controls* beside custom Hooks, and its banner said 10 of them are on in Warn mode by default. Check the documentation before saying this on camera.
- Git sync (CloudFormation deploys a stack from a Git branch) is named in the episode, not built: the Hook checks it the same way, and TRK2.01 already teaches the GitHub connection.
- **Honest limit:** the deploy role can create app roles named `trk202-*`. In production, add a permissions boundary to those roles so a function can't be given more than its job.

## 12. Sources

- [AWS::CloudFormation::GuardHook](https://docs.aws.amazon.com/AWSCloudFormation/latest/TemplateReference/aws-resource-cloudformation-guardhook.html)
- [Write Guard rules for Hooks](https://docs.aws.amazon.com/cloudformation-cli/latest/hooks-userguide/guard-hooks-write-rules.html)
- [View Hook invocations](https://docs.aws.amazon.com/cloudformation-cli/latest/hooks-userguide/hooks-view-invocations.html)
- [Cloud Control API and Hooks](https://docs.aws.amazon.com/cloudcontrolapi/latest/userguide/security-hooks.html)
- [Proactive controls as Hooks](https://docs.aws.amazon.com/cloudformation-cli/latest/hooks-userguide/proactive-controls-hooks.html)
- [CloudFormation pricing](https://aws.amazon.com/cloudformation/pricing/)
