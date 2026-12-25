# AWS-TRK2.01 · Click-through guide: Building a Secure CI/CD Pipeline on AWS

This builds the same pipeline by hand in the AWS console, in **US East (N. Virginia) us-east-1**. It reaches **the same end state as `terraform apply`**, and each step names its matching code. Run `python scripts/lab.py status` at the end, whichever path you took. Terraform is faster; this guide shows where everything lives. Each step gives the click path first; a direct link, where there is one, is only a shortcut.

> **Screenshots:** captured on 2026-12-25 from a live run of this lab in us-east-1, with account IDs, ARNs and commit owners blurred. Console labels move; if yours differ, look for the same names.

This guide has two parts. **Part A** is the Terraform run, command by command, with the real output. **Part B** builds and checks the same thing by hand in the console. Do either one, then compare what you see with the pictures.

**Where things live.** The code services (CodePipeline, CodeBuild, CodeDeploy, CodeCommit, CodeArtifact) sit in one area of the console called **Developer Tools**. Open any of them and the left-hand menu lists all of them, plus a **Settings** section shared between them (connections, notifications). It isn't a service of its own.

# Part A · The Terraform run

Run these from the lab folder. The Terraform commands run in `terraform/`.

### A1. Initialise and validate
`init` downloads the exact provider versions in the lock file. `validate` checks the code without touching AWS.

![Terminal: terraform init succeeds and validate says the configuration is valid](img/trk2-01-iac-01-init.png)
*Captured 2026-12.*

### A2. Read the plan before you build
Copy `terraform.tfvars.example` to `terraform.tfvars` and fill in your two account IDs and your fork. The plan should say **58 to add, 0 to change, 0 to destroy**. If it wants to change or destroy anything, you're pointing at a state that isn't empty.

How to explain it: `module.staging_server` and `module.prod_server` are the same module called twice, with a different AWS account behind each one.

![Terminal: terraform plan listing 58 resources to add](img/trk2-01-iac-02-plan.png)
*Captured 2026-12.*

### A3. Apply
It took about 3 minutes. Note `connection_status = "PENDING"`: Terraform can create the GitHub connection, but only a person can finish it (step 2 in Part B). The pipeline's first run fails at Source for the same reason, and that's expected.

![Terminal: apply complete, 58 added, with the connection still PENDING](img/trk2-01-iac-03-apply.png)
*Captured 2026-12.*

![Terminal: terraform state list showing both servers and the shared pipeline resources](img/trk2-01-iac-04-state.png)
*Captured 2026-12.*

### A4. Check the door into production before using it
`simulate` asks IAM what the production deploy role may do. `intruder` tries to use that role as two other administrators. Only one deployment, to one application, is allowed, and nobody but the pipeline can use the role.

![Terminal: CreateDeployment on the claims API allowed, everything else implicitDeny, both other admins refused](img/trk2-01-iac-05-door.png)
*Captured 2026-12.*

### A5. Release 1.0.0 and stop at the gate
Finish the GitHub handshake, then push a change under `app/`. Staging serves 1.0.0. Production has nothing yet (`exit status 7` is curl finding no server), because the approval is still waiting.

![Terminal: Approve InProgress, staging serves 1.0.0, production has no app](img/trk2-01-iac-06-gate.png)
*Captured 2026-12.*

### A6. Push a bad commit
Change `CLAIM_ID` to `.+` and push. Build fails, so Staging, Approve and Production still show the previous release, and both servers keep serving 1.0.0.

![Terminal: the run fails at Build and both servers still serve 1.0.0](img/trk2-01-iac-07-bad-commit.png)
*Captured 2026-12.*

The Lambda reads the failed log and names the test and the assertion. The model's explanation is empty here because the recording account's Bedrock quota is 0. With quota, `model_explanation` is filled in.

![Terminal: code summary naming the failed test; the model call was throttled](img/trk2-01-iac-08-explainer.png)
*Captured 2026-12.*

### A7. Fix it, approve it, and see who deployed
The corrected 1.1.0 passes 4 tests, waits at the gate, and reaches production only after `approve`. CloudTrail in the production account names the role that made the deployment.

![Terminal: every stage succeeded, both servers serve 1.1.0, CloudTrail names the pipeline-deploy role](img/trk2-01-iac-09-released.png)
*Captured 2026-12.*

### A8. Tear down
![Terminal: destroy complete, 58 destroyed](img/trk2-01-iac-10-destroy.png)
*Captured 2026-12.*

Then delete the demo branch on GitHub.

# Part B · The same build in the console

## 1. The two accounts, and how to move between them
*Code: `terraform/versions.tf` (the `tooling` and `prod` providers) and `terraform.tfvars.example`.*

You need a **tooling** account (pipeline, builds, artifacts) and a **production** account. Check the tooling account's CodeBuild quota first (step 5.7): a brand-new account may have it at 0. In an AWS Organization, each member account has a role called `OrganizationAccountAccessRole` that the management account can step into.

1. Sign in to the management account as an **IAM user** (or through IAM Identity Center). **The root user can't switch roles**: the Switch role page answers *"The selected session doesn't have permission to switch to that role"*.
2. Top right, click your account name. If you see **Switch role**, click it. If multi-session is on, you see **Add session** instead: click the **arrow beside it** → **Switch role** → **New role**. Enter the tooling account ID, role `OrganizationAccountAccessRole`, display name `tooling`. Repeat for `production`.
3. The account menu now lists both; click one to move into it. The top bar shows which account you're in.
4. Check the **Region** selector (top right) says **US East (N. Virginia)** in each account. Switching role can land you in another Region (in our run it was Ohio), and resources in another Region are invisible here.

![Account menu: the arrow beside Add session opens Switch role, with New role at the top](img/trk2-01-step-01-switch-role-menu.png)
*Captured 2026-12.*

![Switch Role page: account ID, OrganizationAccountAccessRole, display name production](img/trk2-01-step-01-switch-role-form.png)
*Captured 2026-12.*

## 2. Connect GitHub
*Code: `terraform/source.tf` (`aws_codestarconnections_connection.github`).*

_In the tooling account._ This creates the link that lets AWS read your repository and hear about pushes. See the README section *How AWS talks to GitHub* for why.

1. Fork this repository on GitHub and create a branch named `trk201-pipeline-demo`.
2. Search bar → **CodePipeline** → open it. In the left menu (**Developer Tools**), expand **Settings** → **Connections** → **Create connection**.
3. Provider **GitHub**, name `halcyon-trk201-github` → **Connect to GitHub**.
4. GitHub opens. Under **App installation**, choose **Install a new app**, then your GitHub account → **Only select repositories** → your fork of `aws-security-labs` → **Install**.
5. Back in AWS → **Connect**. The connection shows **Available**.

If Terraform created the connection, it's already in the list as **Pending**: open it → **Update pending connection** and do steps 4–5.

![Settings, Connections: halcyon-trk201-github, Pending](img/trk2-01-step-02-connection-pending.png)
*Captured 2026-12.*

To check what the app can see: GitHub → your photo → **Settings** → **Applications** → **AWS Connector for GitHub** → **Configure** → **Repository access**. GitHub asks you to confirm your identity first, so there's no picture of that page here.

![Settings, Connections: halcyon-trk201-github, Available](img/trk2-01-step-02-connection-available.png)
*Captured 2026-12.*

## 3. Halcyon's package repository
*Code: `terraform/source.tf` (the CodeArtifact domain and both repositories).*

_Tooling account._
1. Search bar → **CodeArtifact** → **Domains** → **Create domain**: `halcyon-trk201-packages`. Keep the AWS managed key.
2. **Repositories** → **Create repository**: name `pypi-store`, public upstream **pypi-store**. This one caches the public PyPI index.
3. **Create repository** again: name `claims`, upstream repository `pypi-store`. Builds read from `claims` only.
4. Open `claims` → **View connection instructions** → **pip**: that `aws codeartifact login --tool pip` line is what the buildspec runs.

![CodeArtifact repositories: claims and pypi-store in the halcyon-trk201-packages domain](img/trk2-01-step-03-codeartifact-repos.png)
*Captured 2026-12.*

## 4. The artifact key and bucket
*Code: `terraform/kms_artifacts.tf`.*

_Tooling account._ Cross-account deploys need a **customer managed** key: the default `aws/s3` key can't be shared with another account.
1. Search bar → **Key Management Service** → **Customer managed keys** → **Create key**: Symmetric, Encrypt and decrypt. Alias `halcyon-trk201-artifacts`.
2. Key users: add the build role, the pipeline role, and under **Other AWS accounts** the production account ID.
3. Copy the key's **ARN**. Pipelines must refer to it by ARN or key ID, because an alias only resolves inside the account that made it.
4. Search bar → **S3** → **Create bucket** `halcyon-trk201-artifacts-<random>`: Block all public access on; Default encryption **SSE-KMS** with the key above.
5. **Permissions → Bucket policy:** allow the production account's deploy role and server role `s3:GetObject` and `s3:ListBucket`, and deny any request without TLS. The full policy is in [terraform/kms_artifacts.tf](../terraform/kms_artifacts.tf).

![KMS key policy: ProdReadsArtifacts lets two production roles decrypt](img/trk2-01-step-04-kms-key-users.png)
*Captured 2026-12.*

![Artifact bucket properties: SSE-KMS with the customer managed key, Bucket Key enabled](img/trk2-01-step-04-bucket-encryption.png)
*Captured 2026-12.*

## 5. The build
*Code: `terraform/build.tf`.*

_Tooling account._
1. Search bar → **CodeBuild** → **Build projects** → **Create build project**: name `halcyon-trk201-build`.
2. **Source:** leave it for now: the pipeline supplies the source.
3. **Environment:** Managed image, **Amazon Linux**, Standard runtime, image `aws/codebuild/amazonlinux-x86_64-standard:5.0`, compute **2 vCPUs, 4 GiB memory** (that's `BUILD_GENERAL1_SMALL`).
4. **Additional configuration → Environment variables:** `CA_DOMAIN`, `CA_OWNER` (the tooling account ID), `CA_REPO` = `claims`. Under **Encryption key**, choose the KMS key from step 4.
5. **Buildspec:** *Use a buildspec file*, name `aws-trk2-devops-devsecops/AWS-TRK2.01-secure-cicd-pipeline/app/buildspec.yml`.
6. **Logs:** CloudWatch Logs on.
7. Check the quota before the first run: search bar → **Service Quotas** → **AWS services** → **AWS CodeBuild** → *Concurrently running builds for Linux/Small environment*. If the **Applied** value is 0, choose **Request increase at account level** and ask for 2.

![Build project: Amazon Linux standard 5.0, 2 vCPUs and 4 GiB, not privileged, buildspec path](img/trk2-01-step-05-build-environment.png)
*Captured 2026-12.*

![Service Quotas: CodeBuild Linux/Small, applied value 15, AWS default 1](img/trk2-01-step-05-codebuild-quota.png)
*Captured 2026-12.*

## 6. The servers and CodeDeploy
*Code: `terraform/servers.tf` and `terraform/modules/server/main.tf`.*

_Do this once in the tooling account (stage `staging`) and once in the production account (stage `production`)._
1. **EC2 → Launch instance:** Amazon Linux 2023, `t3.micro` (a t3.nano ran out of memory installing the agent), name `halcyon-trk201-<stage>`, public subnet, **no inbound rules** in the security group. **IAM instance profile:** a role with `AmazonSSMManagedInstanceCore` plus read access to the artifact bucket and `kms:Decrypt` on the key.
2. **Advanced details → User data:** the CodeDeploy agent install from [terraform/modules/server/main.tf](../terraform/modules/server/main.tf).
3. Search bar → **CodeDeploy** → **Applications** → **Create application**: `halcyon-trk201-claims-api`, platform **EC2/On-premises**.
4. **Create deployment group** `<stage>`: service role with `AWSCodeDeployRole`; **Amazon EC2 instances**, tag `Name` = `halcyon-trk201-<stage>`; deployment configuration **CodeDeployDefault.AllAtOnce**; **Rollbacks:** roll back when a deployment fails. No load balancer.

![CodeDeploy staging deployment group: in-place, all at once, rollback enabled, selected by Name tag](img/trk2-01-step-06-deployment-group.png)
*Captured 2026-12.*

## 7. The only door into production
*Code: `terraform/servers.tf` (`aws_iam_role.prod_deploy`).*

_Production account._
1. Search bar → **IAM** → **Roles** → **Create role** → **Custom trust policy**: trust only the pipeline's role in the tooling account (`arn:aws:iam::<tooling-id>:role/halcyon-trk201-pipeline`). Name it `halcyon-trk201-pipeline-deploy`.
2. Add an inline policy: CodeDeploy actions on **this application and its deployment group only**, read on the artifact bucket, and `kms:Decrypt` on the key. Copy it from [terraform/servers.tf](../terraform/servers.tf).
3. Check it: **IAM → Roles → the role → Trust relationships** names one principal, and nothing else can assume it.

![IAM trust relationship: the pipeline role is the only principal](img/trk2-01-step-07-door-trust-policy.png)
*Captured 2026-12.*

## 8. The pipeline
*Code: `terraform/pipeline.tf`.*

_Tooling account._
1. Search bar → **CodePipeline** → **Create pipeline** → **Build custom pipeline**: name `halcyon-trk201-claims`, execution mode **Queued**. Pipeline type V2 is the default.
2. **Advanced settings → Artifact store:** the bucket from step 4; **Encryption key:** customer managed, paste the key **ARN**.
3. **Source:** GitHub (via GitHub App), the connection from step 2, your fork, branch `trk201-pipeline-demo`. Output artifact format **CodePipeline default**.
4. **Trigger:** filter type **Push**, branch `trk201-pipeline-demo`, file path include `aws-trk2-devops-devsecops/AWS-TRK2.01-secure-cicd-pipeline/app/**`.
5. **Build:** AWS CodeBuild, the project from step 5.
6. **Deploy:** AWS CodeDeploy, application `halcyon-trk201-claims-api`, group `staging` (the tooling account's own).
7. After it's created: **Edit** → **+ Add stage** `Approve` → action provider **Manual approval**, with a comment for the approver. Then **+ Add stage** `Production`.
8. **The production deploy action can't be added in the console**: AWS documents that cross-account actions are added through the CLI. In **CloudShell**: `aws codepipeline get-pipeline --name halcyon-trk201-claims > p.json`, add a CodeDeploy action whose `roleArn` is the production deploy role, remove the `metadata` block, then `aws codepipeline update-pipeline --cli-input-json file://p.json`. The action JSON is in [terraform/pipeline.tf](../terraform/pipeline.tf).

To read a finished pipeline: the tabs across the top are **Pipeline**, **Executions**, **Triggers**, **Settings** and **Tags**.

![CodePipeline: Source, Build, Staging, Approve and Production, all succeeded](img/trk2-01-step-08-pipeline-stages.png)
*Captured 2026-12.*

**Where the push trigger is:** not in the **Triggers** tab. That tab lists only EventBridge triggers, so it's empty here. Choose **Edit** and look at **Edit: Git Triggers**.

![The Triggers tab lists EventBridge triggers only, and is empty](img/trk2-01-step-08-triggers-tab-empty.png)
*Captured 2026-12.*

![Edit view: the Git push trigger with its branch and file-path filter](img/trk2-01-step-08-trigger-filter.png)
*Captured 2026-12.*

![Settings tab: pipeline type V2, execution mode QUEUED](img/trk2-01-step-08-settings.png)
*Captured 2026-12.*

## 9. Run it
*Code: `scripts/lab.py` (`status`, `tests`, `approve`, `version`, `prodtrail`).*

1. Push a change under `app/` to the demo branch. **CodePipeline → Pipelines → halcyon-trk201-claims**: the run appears with your commit message.
2. **Build** → **View details** → **Reports**: the test report, one line per test.
3. When **Approve** is waiting, click the **ReleaseManagerApproval** action in that stage. In the **Review** window, read the comment, choose **Approve**, write why, then **Submit**. The approval records who approved and why.
4. **Production** succeeds. In the production account: **CodeDeploy → Deployments** shows the deployment; **CloudTrail → Event history**, event name `CreateDeployment`, shows it was made by the `halcyon-trk201-pipeline-deploy` role.
5. Check what the server serves: **Systems Manager → Run Command → AWS-RunShellScript** on the production instance: `curl -s localhost:8080/version`.

![CodeBuild test report: 100% pass rate, 3 test cases](img/trk2-01-step-09-test-report.png)
*Captured 2026-12.*

![The pipeline waiting at Approve; Production has not run](img/trk2-01-step-09-waiting-for-approval.png)
*Captured 2026-12.*

![Review window: Approve selected with the reason written in](img/trk2-01-step-09-approval.png)
*Captured 2026-12.*

![The approval is recorded and Production is next](img/trk2-01-step-09-approved.png)
*Captured 2026-12.*

![Production succeeded](img/trk2-01-step-09-production-released.png)
*Captured 2026-12.*

In the production account:

![Production CodeDeploy: the deployment succeeded](img/trk2-01-step-09-prod-deployments.png)
*Captured 2026-12.*

![Production CloudTrail: CreateDeployment by halcyon-trk201-pipeline-deploy, invoked by codepipeline.amazonaws.com](img/trk2-01-step-09-cloudtrail-deploy.png)
*Captured 2026-12.*

## 10. Break it, then fix it
*Code: `app/claims_api/server.py` and `app/tests/test_claims.py`.*

1. On the demo branch, change `CLAIM_ID` to `re.compile(r".+")`, set `VERSION` to `1.1.0`, and push.
2. **CodePipeline → the pipeline:** Build turns red. The stages after it still show the previous release.
3. Click the **TestAndPackage** action → **View in CodeBuild** → **Reports** for the failed report, or **Build logs** for the assertion (`assert 404 == 400`).
4. Fix the pattern to `r"^(CLM-\d{4}|PRT-\d{6})$"`, add a test for a partner reference, and push again. This time it passes and waits for your approval.
5. **Executions** tab: the good release, the stopped one and the fix, each with its commit.

![GitHub: the three commits on the demo branch](img/trk2-01-step-10-commits.png)
*Captured 2026-12.*

![The pipeline stopped at Build; later stages still hold release 1.0.0](img/trk2-01-step-10-bad-commit-stopped.png)
*Captured 2026-12.*

![CodeBuild Reports tab: the test report failed](img/trk2-01-step-10-failed-report.png)
*Captured 2026-12.*

![CodeBuild build log for the failed run](img/trk2-01-step-10-build-log.png)
*Captured 2026-12.*

![Execution history: succeeded, failed, succeeded, and the expected first failure before the handshake](img/trk2-01-step-10-execution-history.png)
*Captured 2026-12.*

## 11. Clean up
*Code: `terraform destroy`.*

Delete in this order: the pipeline, the CodeBuild project and report group, the CodeDeploy applications, the EC2 instances, VPCs and roles in both accounts, the CodeArtifact repositories and domain, the bucket (empty it first), and **schedule the key for deletion** (7 days; not charged while it waits). In GitHub: delete the demo branch, and remove the repository from the AWS Connector app if you're done with it.
