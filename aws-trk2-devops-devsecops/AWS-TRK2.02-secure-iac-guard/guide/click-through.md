# AWS-TRK2.02 · Click-through guide: Securing Infrastructure as Code on AWS with CloudFormation Guard

These steps reach **the same end state as `terraform apply`** in `terraform/`, and each step names its matching code. Run `python scripts/lab.py status` at the end, whichever path you took. Region: **US East (N. Virginia) us-east-1**. Each step gives the click path first (search bar → service → left menu → page).

> **Screenshots:** captured 2026-12-16 from the lab's real objects, with account IDs, organization ID and ARNs blurred.

You need three places: the **management account** (signed in as an IAM user, not root), and the **development** and **production** accounts, reached with **Switch role** (top right, your account name → Switch role → account ID, role `OrganizationAccountAccessRole`).

# Part A · The infrastructure-as-code run

Run Terraform in `terraform/`, and everything else from the lab folder. Every picture is the real output of the 2026-12-25 run, with account and organization IDs masked.

### A1. Initialise, validate, plan
Fill in `terraform.tfvars` with your OU and development account first. The plan should say **19 to add, 0 to change, 0 to destroy**.

![Terminal: terraform init and validate succeed](img/trk2-02-iac-01-init.png)
*Captured 2026-12.*

![Terminal: terraform plan listing 19 resources to add](img/trk2-02-iac-02-plan.png)
*Captured 2026-12.*

### A2. Apply
Terraform creates one StackSet. CloudFormation then builds the baseline stack in both accounts, so most of the wait (about a minute and a half) is `aws_cloudformation_stack_set_instance`.

![Terminal: apply complete, 19 added](img/trk2-02-iac-03-apply.png)
*Captured 2026-12.*

### A3. Check the guard is on
Both stack instances are **CURRENT**, and the Hook is **ENABLED** in **FAIL** mode on both targets in both accounts. The rules object has a version ID, and only the Hook roles in the Organization can read it.

![Terminal: both stack instances current, the Hook enabled in both accounts, and the four rules](img/trk2-02-iac-04-baseline.png)
*Captured 2026-12.*

### A4. Try each exit as the developer
**Exit 1, raw CloudFormation.** The VPC passes. The security group fails before it's created, and the result names the rule and the exact property.

![Terminal: WorkerSecurityGroup blocked by halcyon_internet_ingress_https_only](img/trk2-02-iac-05-exit1-raw.png)
*Captured 2026-12.*

**Exit 2, the AI-written CDK app.** CDK turns into CloudFormation, so the same Hook sees it. The first failure is the bucket. Fix that, run it again, and the security group is next. The Hook checks one resource at a time, so expect to go round more than once.

![Terminal: cdk deploy fails, the bucket does not block public access](img/trk2-02-iac-06-exit2-cdk.png)
*Captured 2026-12.*

![Terminal: with the bucket fixed, cdk deploy fails on the security group](img/trk2-02-iac-07-exit2b-cdk.png)
*Captured 2026-12.*

**Exit 3, SAM.** The Hook checks the resources SAM generates, so the public function URL is caught.

![Terminal: ClaimsLookupUrl blocked by halcyon_function_url_iam_auth](img/trk2-02-iac-08-exit3-sam.png)
*Captured 2026-12.*

**Exit 4, Terraform.** The `awscc` provider goes through Cloud Control API, which the Hook also covers.

![Terminal: terraform apply fails with the Hook name and the rule that failed](img/trk2-02-iac-09-exit4-awscc.png)
*Captured 2026-12.*

**Exit 5, straight to the EC2 API.** Hooks don't see this path. The developer role can't write to EC2, so IAM refuses it. This is why the design needs both.

![Terminal: UnauthorizedOperation on both EC2 calls](img/trk2-02-iac-10-exit5-direct.png)
*Captured 2026-12.*

**An administrator in production.** The rule applies to everyone who deploys through CloudFormation.

![Terminal: an administrator in production is blocked by the same rule](img/trk2-02-iac-11-prod-admin.png)
*Captured 2026-12.*

### A5. Read the verdict, then fix it
Code pulls out the rule, the property and the fix. The model's explanation is missing here because the recording account's Bedrock quota is 0.

![Terminal: code summary of the blocked bucket; the model call was throttled](img/trk2-02-iac-12-explain.png)
*Captured 2026-12.*

![Terminal: the fixed CDK app reaches CREATE_COMPLETE and every resource passes the Hook](img/trk2-02-iac-13-fixed.png)
*Captured 2026-12.*

### A6. The safe way out, and the stress test
The team launches the approved product with an office range, and it works. With `0.0.0.0/0`, the template constraint refuses it.

![Terminal: office range succeeds, 0.0.0.0/0 is refused](img/trk2-02-iac-14-catalog.png)
*Captured 2026-12.*

![Terminal: every attempt to remove the guard is denied, and the Hook is still enabled](img/trk2-02-iac-15-stress.png)
*Captured 2026-12.*

### A7. Tear down
Run `python scripts/lab.py cleanup` first, then `terraform destroy`.

![Terminal: destroy complete, 19 destroyed](img/trk2-02-iac-16-destroy.png)
*Captured 2026-12.*

# Part B · The same build in the console

## 1. Let StackSets work with your Organization
*Code: none (a one-time Organization setting; this lab expects it to be on already).*

_Management account._
1. Search bar → **AWS Organizations** → left menu **Services** → **CloudFormation StackSets**.
2. Check **Trusted access** says *Access enabled*. If not: search bar → **CloudFormation** → left menu **StackSets** → the banner **Enable trusted access**.

![Organizations Services page: AWS CloudFormation StackSets, trusted access Enabled](img/trk2-02-step-01-trusted-access.png)
*Captured 2026-12. Console labels move; if yours differ, look for the same names.*

## 2. The rules bucket
*Code: `terraform/rules.tf` and `rules/halcyon.guard`.*

_Management account._
1. Search bar → **S3** → **Create bucket**: `halcyon-trk202-guard-rules-<random>`, Block all public access on, Bucket Versioning on.
2. Open the bucket → **Upload** → `rules/halcyon.guard` into a folder `rules/`.
3. **Permissions** tab → **Bucket policy** → paste the policy from `terraform/rules.tf`: read for roles named `halcyon-trk202-hook-exec` in your Organization (`aws:PrincipalOrgID`), and deny any request without TLS.
4. Open `halcyon.guard` → **Open** to read it. Each rule ends with a `Violation` and a `Fix` line.

![The rules bucket: rules/halcyon.guard, versions shown](img/trk2-02-step-02-rules-object.png)
*Captured 2026-12. Console labels move; if yours differ, look for the same names.*
![Rules bucket policy: read only for halcyon-trk202-hook-exec roles inside the Organization](img/trk2-02-step-02-bucket-policy.png)
*Captured 2026-12. Console labels move; if yours differ, look for the same names.*

## 3. The baseline StackSet
*Code: `terraform/baseline.tf` and `baseline/baseline.yaml`.*

_Management account._
1. Search bar → **CloudFormation** → left menu **StackSets** → **Create StackSet**.
2. **Permissions:** *Service-managed permissions*. **Template:** Upload a template file → `baseline/baseline.yaml` → Next.
3. Name `halcyon-trk202-baseline`. Parameters: `RulesBucket` = the bucket from step 2, `RulesKey` = `rules/halcyon.guard`, `GovernanceAccountId` = this account's ID, `HookFailureMode` = `FAIL` → Next.
4. **Capabilities:** tick *I acknowledge that AWS CloudFormation might create IAM resources with custom names* → Next.
5. **Deployment targets:** *Deploy to organizational units*, the OU ID that holds development and production. **Automatic deployment:** Activated; account removal behaviour: *Delete stacks*. **Region:** US East (N. Virginia). **Deployment options:** maximum concurrent accounts 2, failure tolerance 0 → Submit.
6. Open the StackSet → **Stack instances** tab: both accounts reach **CURRENT**.

![StackSet halcyon-trk202-baseline: two stack instances (development, production), SUCCEEDED](img/trk2-02-step-03-stack-instances.png)
*Captured 2026-12. Console labels move; if yours differ, look for the same names.*

## 4. Check the Hook in an account
*Code: the `GuardHook` resource in `baseline/baseline.yaml`.*

_Development account (Switch role)._
1. Search bar → **CloudFormation** → left menu **Hooks**. The page lists *proactive controls*: AWS-managed groups first, then **Custom controls** → `Halcyon::Guard::Baseline`. (The AWS-managed controls are AWS's own; leave them as they are.)
2. Open it → **Configuration**: status Enabled, failure mode **Fail**, targets **Resource** and **Cloud Control**, actions Create and Update, rules location `s3://…/rules/halcyon.guard`.
3. Left menu **Stacks**: `StackSet-halcyon-trk202-baseline-…` holds the Hook and the three roles. Do the same check in production.

![Hooks page in development: Halcyon::Guard::Baseline under Custom controls, Fail mode, targets Resource and Cloud-control, Enabled](img/trk2-02-step-04-hook-config.png)
*Captured 2026-12. Console labels move; if yours differ, look for the same names.*

## 5. Exit 1 in the console: the bad template
*Code: `exits/raw/bad-claims-worker.yaml`; `python scripts/lab.py exit1` does the same as the developer.*

_Development account, as the developer:_ Switch role to the development account ID with role `halcyon-trk202-developer`.
1. Search bar → **CloudFormation** → **Create stack** → *With new resources* → Upload `exits/raw/bad-claims-worker.yaml` → name `trk202-exit1-raw`.
2. **Permissions:** IAM role `halcyon-trk202-cfn-deploy` (the developer can pass it; the developer can't build EC2 resources directly) → Submit.
3. **Events** tab (type `WorkerSecurityGroup` in the search box): the VPC is created, then `WorkerSecurityGroup` is **CREATE_FAILED** with *The following hook(s) failed: [Halcyon::Guard::Baseline]*, and the **Invocations** column marks the Hook red. The stack rolls back. The rule's name is in the invocation (step 6); the Fix text is in the rules file, which `scripts/fix_assistant.py` reads for you.
4. Delete the stack.

![trk202-exit1-raw events: WorkerSecurityGroup CREATE_FAILED, "The following hook(s) failed: Halcyon::Guard::Baseline"](img/trk2-02-step-05-exit1-events.png)
*Captured 2026-12. Console labels move; if yours differ, look for the same names.*

## 6. Exits 2–4 from the command line, results in the console
*Code: `exits/cdk/`, `exits/sam/template.yaml`, `exits/terraform-awscc/main.tf`; `lab.py exit2`, `exit3`, `exit4`.*

CDK, SAM and Terraform run from a terminal (`python scripts/lab.py exit2` and so on). The console shows the verdicts:
1. _Development account._ Search bar → **CloudFormation** → left menu **Hooks** → **Invocation summary** (last 90 days).
2. Type `Failed` in the search box, then **Search more** until the list stops growing. Each row's *Result message* names the rule: `trk202-claims-worker` (CDK: the bucket, then the security group), `trk202-exit3-sam` (the function URL), `trk202-exit1-raw`, and three targets that are request IDs instead of stack names: those are Terraform's Cloud Control calls.

![Invocation summary filtered to Failed: ten blocks across exit 1, CDK, SAM and Cloud Control, each naming the rule that failed](img/trk2-02-step-06-invocation-summary.png)
*Captured 2026-12. Console labels move; if yours differ, look for the same names.*

## 7. The safe way: a Service Catalog product
*Code: `terraform/catalog.tf` and `catalog/claims-worker-network.yaml`.*

_Development account (admin)._
1. Search bar → **Service Catalog** → left menu **Administration → Portfolios** → **Create portfolio**: `Halcyon approved building blocks`, owner Halcyon Cloud Governance.
2. Left menu **Product list** → **Create product**: `Claims worker network`, CloudFormation template from a file → `catalog/claims-worker-network.yaml`, version `v1`. Add it to the portfolio.
3. Open the portfolio → **Constraints** → **Create constraint**:
   - **Launch**, IAM role `halcyon-trk202-catalog-launch` (the role builds the stack, so the team needs no EC2 permissions).
   - **Template**, the rule from `terraform/catalog.tf`: `AdminCidr` must be one of Halcyon's office ranges.
4. **Access** tab → **Grant access** → Roles → `halcyon-trk202-developer`.

![Portfolio Halcyon approved building blocks: a LAUNCH and a TEMPLATE constraint on Claims worker network](img/trk2-02-step-07-constraints.png)
*Captured 2026-12. Console labels move; if yours differ, look for the same names.*

## 8. Launch it as a team
*Code: `python scripts/lab.py catalog`.*

_Development account, as the developer._
1. Search bar → **Service Catalog** → left menu **Products** → `Claims worker network` → **Launch product**.
2. Name `trk202-worker-office`, `AdminCidr` = `10.60.0.0/24` → Launch. It succeeds (the Hook checks this stack too, and it passes).
3. Launch again as `trk202-worker-world` with `AdminCidr` = `0.0.0.0/0`. The product goes to **Error**: its stack fails parameter validation on the template constraint and rolls back with nothing built. **Provisioned products** (access filter **Account**) → **View details** shows the message.

![Provisioned products: trk202-worker-office Available, trk202-worker-world Error](img/trk2-02-step-08-launch-ok.png)
*Captured 2026-12. Console labels move; if yours differ, look for the same names.*
![The Error details: parameter validation failed, admin access allowed only from 10.60.0.0/24 or 10.70.0.0/24](img/trk2-02-step-08-launch-refused.png)
*Captured 2026-12. Console labels move; if yours differ, look for the same names.*

## 9. The stress test: try to switch it off
*Code: `python scripts/lab.py stress`.*

_Development account, as the developer._
1. **CloudFormation → Hooks** → **Custom controls** → `Halcyon::Guard::Baseline` → the pencil in the **Status** column → **Disabled** → ✓. The console answers *Failed to update status* (the role's `NeverTheGuard` deny). Press ✕ to close the editor.
2. **Stacks** → the baseline stack → **Delete**: denied.
3. Back in the admin role, the Hook is still Enabled.

![As the developer, setting the Hook to Disabled returns "Failed to update status"](img/trk2-02-step-09-disable-denied.png)
*Captured 2026-12. Console labels move; if yours differ, look for the same names.*

## 10. Clean up
*Code: `python scripts/lab.py cleanup`, then `terraform destroy`.*
1. **Service Catalog → Provisioned products**: terminate `trk202-*`. **CloudFormation → Stacks**: delete any `trk202-*` stack.
2. _Management account._ **CloudFormation → StackSets** → the StackSet → **Actions → Delete stacks from StackSet** (the OU, the Region), wait, then **Delete StackSet**.
3. Delete the Service Catalog portfolio (remove product, constraints and access first), the product, the launch role, and both buckets (empty them first, including object versions).
