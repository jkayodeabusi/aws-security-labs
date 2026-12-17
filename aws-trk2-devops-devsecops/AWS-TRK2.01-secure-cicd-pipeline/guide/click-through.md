# AWS-TRK2.01 · Click-through guide: Building a Secure CI/CD Pipeline on AWS

This builds the same pipeline by hand in the AWS console, in **US East (N. Virginia) us-east-1**. It reaches **the same end state as `terraform apply`**, and each step names its matching code. Run `python scripts/lab.py status` at the end, whichever path you took. Terraform is faster; this guide shows where everything lives. Each step gives the click path first; a direct link, where there is one, is only a shortcut.

> **Screenshots: pending.** The lab was built, tested and torn down on 2026-12-16, before this guide got its pictures.
> They're captured on the next deploy (one per step, from the lab's real objects, account IDs redacted). Until then,
> each step lists the screenshot it will get.

**Where things live.** The code services (CodePipeline, CodeBuild, CodeDeploy, CodeCommit, CodeArtifact) sit in one area of the console called **Developer Tools**. Open any of them and the left-hand menu lists all of them, plus a **Settings** section shared between them (connections, notifications). It isn't a service of its own.

## 1. The two accounts, and how to move between them
*Code: `terraform/versions.tf` (the `tooling` and `prod` providers) and `terraform.tfvars.example`.*

You need a **tooling** account (pipeline, builds, artifacts) and a **production** account. Check the tooling account's CodeBuild quota first (step 5.7): a brand-new account may have it at 0. In an AWS Organization, each member account has a role called `OrganizationAccountAccessRole` that the management account can step into.

1. Sign in to the management account as an **IAM user** (or through IAM Identity Center). **The root user can't switch roles**: the Switch role page answers *"The selected session doesn't have permission to switch to that role"*.
2. Top right, click your account name → **Switch role**. Enter the tooling account ID, role `OrganizationAccountAccessRole`, display name `tooling`. Repeat for `production`.
3. The account menu now lists both; click one to move into it. The top bar shows which account you're in.
4. Check the **Region** selector (top right) says **US East (N. Virginia)** in each account. Resources in another Region are invisible here.

📷 *Screenshot pending:* `img/trk2-01-step-01-account-menu.png` · the account menu listing tooling and production after Switch role.

## 2. Connect GitHub
*Code: `terraform/source.tf` (`aws_codestarconnections_connection.github`).*

_In the tooling account._ This creates the link that lets AWS read your repository and hear about pushes. See the README section *How AWS talks to GitHub* for why.

1. Fork this repository on GitHub and create a branch named `trk201-pipeline-demo`.
2. Search bar → **CodePipeline** → open it. In the left menu (**Developer Tools**), expand **Settings** → **Connections** → **Create connection**.
3. Provider **GitHub**, name `halcyon-trk201-github` → **Connect to GitHub**.
4. GitHub opens. Under **App installation**, choose **Install a new app**, then your GitHub account → **Only select repositories** → your fork of `aws-security-labs` → **Install**.
5. Back in AWS → **Connect**. The connection shows **Available**.

If Terraform created the connection, it's already in the list as **Pending**: open it → **Update pending connection** and do steps 4–5.

📷 *Screenshot pending:* `img/trk2-01-step-02-github-app-repo.png` · GitHub: the AWS Connector app with access to one repository.

📷 *Screenshot pending:* `img/trk2-01-step-02-connection-available.png` · Settings > Connections: halcyon-trk201-github, Available.

## 3. Halcyon's package repository
*Code: `terraform/source.tf` (the CodeArtifact domain and both repositories).*

_Tooling account._
1. Search bar → **CodeArtifact** → **Domains** → **Create domain**: `halcyon-trk201-packages`. Keep the AWS managed key.
2. **Repositories** → **Create repository**: name `pypi-store`, public upstream **pypi-store**. This one caches the public PyPI index.
3. **Create repository** again: name `claims`, upstream repository `pypi-store`. Builds read from `claims` only.
4. Open `claims` → **View connection instructions** → **pip**: that `aws codeartifact login --tool pip` line is what the buildspec runs.

📷 *Screenshot pending:* `img/trk2-01-step-03-codeartifact-repos.png` · CodeArtifact: claims with upstream pypi-store, pypi-store connected to public:pypi.

## 4. The artifact key and bucket
*Code: `terraform/kms_artifacts.tf`.*

_Tooling account._ Cross-account deploys need a **customer managed** key: the default `aws/s3` key can't be shared with another account.
1. Search bar → **Key Management Service** → **Customer managed keys** → **Create key**: Symmetric, Encrypt and decrypt. Alias `halcyon-trk201-artifacts`.
2. Key users: add the build role, the pipeline role, and under **Other AWS accounts** the production account ID.
3. Copy the key's **ARN**. Pipelines must refer to it by ARN or key ID, because an alias only resolves inside the account that made it.
4. Search bar → **S3** → **Create bucket** `halcyon-trk201-artifacts-<random>`: Block all public access on; Default encryption **SSE-KMS** with the key above.
5. **Permissions → Bucket policy:** allow the production account's deploy role and server role `s3:GetObject` and `s3:ListBucket`, and deny any request without TLS. The full policy is in [terraform/kms_artifacts.tf](../terraform/kms_artifacts.tf).

📷 *Screenshot pending:* `img/trk2-01-step-04-kms-key-users.png` · the customer managed key: key users and the production account.

📷 *Screenshot pending:* `img/trk2-01-step-04-bucket-encryption.png` · the artifact bucket: SSE-KMS with that key, public access blocked.

## 5. The build
*Code: `terraform/build.tf`.*

_Tooling account._
1. Search bar → **CodeBuild** → **Build projects** → **Create build project**: name `halcyon-trk201-build`.
2. **Source:** leave it for now: the pipeline supplies the source.
3. **Environment:** Managed image, **Amazon Linux**, Standard runtime, image `aws/codebuild/amazonlinux-x86_64-standard:5.0`, compute **3 GB memory, 2 vCPUs** (that's `BUILD_GENERAL1_SMALL`).
4. **Additional configuration → Environment variables:** `CA_DOMAIN`, `CA_OWNER` (the tooling account ID), `CA_REPO` = `claims`. Under **Encryption key**, choose the KMS key from step 4.
5. **Buildspec:** *Use a buildspec file*, name `aws-trk2-devops-devsecops/AWS-TRK2.01-secure-cicd-pipeline/app/buildspec.yml`.
6. **Logs:** CloudWatch Logs on.
7. Check the quota before the first run: search bar → **Service Quotas** → **AWS services** → **AWS CodeBuild** → *Concurrently running builds for Linux/Small environment*. If the **Applied** value is 0, choose **Request increase at account level** and ask for 2.

📷 *Screenshot pending:* `img/trk2-01-step-05-build-environment.png` · the build project: image, compute, environment variables, buildspec path.

📷 *Screenshot pending:* `img/trk2-01-step-05-codebuild-quota.png` · Service Quotas: CodeBuild Linux/Small, the applied value.

## 6. The servers and CodeDeploy
*Code: `terraform/servers.tf` and `terraform/modules/server/main.tf`.*

_Do this once in the tooling account (stage `staging`) and once in the production account (stage `production`)._
1. **EC2 → Launch instance:** Amazon Linux 2023, `t3.micro` (a t3.nano ran out of memory installing the agent), name `halcyon-trk201-<stage>`, public subnet, **no inbound rules** in the security group. **IAM instance profile:** a role with `AmazonSSMManagedInstanceCore` plus read access to the artifact bucket and `kms:Decrypt` on the key.
2. **Advanced details → User data:** the CodeDeploy agent install from [terraform/modules/server/main.tf](../terraform/modules/server/main.tf).
3. Search bar → **CodeDeploy** → **Applications** → **Create application**: `halcyon-trk201-claims-api`, platform **EC2/On-premises**.
4. **Create deployment group** `<stage>`: service role with `AWSCodeDeployRole`; **Amazon EC2 instances**, tag `Name` = `halcyon-trk201-<stage>`; deployment configuration **CodeDeployDefault.AllAtOnce**; **Rollbacks:** roll back when a deployment fails. No load balancer.

📷 *Screenshot pending:* `img/trk2-01-step-06-deployment-group.png` · CodeDeploy: deployment group, tag filter and rollback on failure.

## 7. The only door into production
*Code: `terraform/servers.tf` (`aws_iam_role.prod_deploy`).*

_Production account._
1. Search bar → **IAM** → **Roles** → **Create role** → **Custom trust policy**: trust only the pipeline's role in the tooling account (`arn:aws:iam::<tooling-id>:role/halcyon-trk201-pipeline`). Name it `halcyon-trk201-pipeline-deploy`.
2. Add an inline policy: CodeDeploy actions on **this application and its deployment group only**, read on the artifact bucket, and `kms:Decrypt` on the key. Copy it from [terraform/servers.tf](../terraform/servers.tf).
3. Check it: **IAM → Roles → the role → Trust relationships** names one principal, and nothing else can assume it.

📷 *Screenshot pending:* `img/trk2-01-step-07-door-trust-policy.png` · IAM: the pipeline-deploy role's trust relationship, one principal.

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

📷 *Screenshot pending:* `img/trk2-01-step-08-pipeline-stages.png` · CodePipeline: Source, Build, Staging, Approve, Production.

📷 *Screenshot pending:* `img/trk2-01-step-08-trigger-filter.png` · the push trigger: branch and file-path filter.

## 9. Run it
*Code: `scripts/lab.py` (`status`, `tests`, `approve`, `version`, `prodtrail`).*

1. Push a change under `app/` to the demo branch. **CodePipeline → Pipelines → halcyon-trk201-claims**: the run appears with your commit message.
2. **Build** → **View details** → **Reports**: the test report, one line per test.
3. When **Approve** is waiting: **Review** → read the comment → **Approve** with a summary. The approval records who approved and why.
4. **Production** succeeds. In the production account: **CodeDeploy → Deployments** shows the deployment; **CloudTrail → Event history**, event name `CreateDeployment`, shows it was made by the `halcyon-trk201-pipeline-deploy` role.
5. Check what the server serves: **Systems Manager → Run Command → AWS-RunShellScript** on the production instance: `curl -s localhost:8080/version`.

📷 *Screenshot pending:* `img/trk2-01-step-09-test-report.png` · CodeBuild: the test report, 3 of 3.

📷 *Screenshot pending:* `img/trk2-01-step-09-approval.png` · the approval with the approver's summary.

📷 *Screenshot pending:* `img/trk2-01-step-09-cloudtrail-deploy.png` · production CloudTrail: CreateDeployment by the pipeline-deploy role.

## 10. Clean up
*Code: `terraform destroy`.*

Delete in this order: the pipeline, the CodeBuild project and report group, the CodeDeploy applications, the EC2 instances, VPCs and roles in both accounts, the CodeArtifact repositories and domain, the bucket (empty it first), and **schedule the key for deletion** (7 days; not charged while it waits). In GitHub: delete the demo branch, and remove the repository from the AWS Connector app if you're done with it.
