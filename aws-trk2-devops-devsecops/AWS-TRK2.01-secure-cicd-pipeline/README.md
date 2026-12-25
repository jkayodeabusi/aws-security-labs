# AWS-TRK2.01 · Building a Secure CI/CD Pipeline on AWS: CodePipeline, CodeBuild, CodeDeploy and CodeArtifact across accounts

**Interactive solution report:** [open it in your browser](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.01-secure-cicd-pipeline/architecture/solution-report.html) (architecture diagram, build phases and the real test results).

> [!NOTE]
> **What the recorded test run didn't show.** The model's explanation of the failed build: the test account's Bedrock quota was 0, so the call was throttled. The code-built summary (failed test, assertion, pytest result) is real. With Bedrock quota in your account, the same Lambda adds the explanation.

**Episode:** Building a Secure CI/CD Pipeline on AWS
**Track 2 · DevOps and DevSecOps · Block D (Ship It)** · _Halcyon Mutual is fictional._

Halcyon Mutual still releases its claims software by copying a zip file to a server. The Head of Engineering wants one rule to be true: **a change reaches production only from a commit, through tests and a human approval, and nothing else can deploy to production.** This lab builds that pipeline across two AWS accounts and proves the rule with real output.

> ⚠️ Billable, but small: about $0.04 an hour (see [COST.md](COST.md)). Run `terraform destroy` the same day.

## First, the words: what are "Developer Tools", CodeBuild and the rest?
If you've used Git, GitHub Actions, Jenkins or an IDE, you already know every idea in this lab. AWS just splits them into separate services.

| You may know it as | AWS service | What it does in this lab |
|---|---|---|
| A Git host (GitHub, GitLab) | **GitHub** through **AWS CodeConnections** (or AWS **CodeCommit**, AWS's own Git host) | Holds the code. The pipeline reads it and starts on every push |
| A CI server or build runner (Jenkins, GitHub Actions runners) | **AWS CodeBuild** | Starts a fresh, throwaway build machine, runs the commands in `buildspec.yml` (install, test, package), then disappears. You pay per build minute |
| A deployment tool (Ansible, a deploy script, Octopus) | **AWS CodeDeploy** | Installs a new version on servers, Lambda or ECS, runs health checks, and rolls back if they fail. Here it uses `appspec.yml` and `scripts/` |
| The pipeline itself (a Jenkinsfile, a GitHub Actions workflow) | **AWS CodePipeline** | The conveyor belt: Source → Build → Staging → Approval → Production. It moves one artifact from stage to stage and stops at the first failure |
| A private package registry (Artifactory, Nexus, a PyPI mirror) | **AWS CodeArtifact** | Every Python package the build installs comes through Halcyon's own repository, which caches PyPI and records what was used |
| A terminal in the browser | **AWS CloudShell** | Run the lab's checks without installing anything |

**"Developer Tools"** isn't a service: it's the section of the AWS console that groups CodePipeline, CodeBuild, CodeDeploy, CodeCommit and CodeArtifact. They share one left-hand menu, and its **Settings** area holds things they all use, such as the GitHub connection.

**None of these is an IDE.** You still write code in your editor: VS Code, JetBrains, or an AI coding tool such as Kiro or Amazon Q Developer. The services above take over once you `git push`.

## How AWS talks to GitHub: the connection
### Why it exists
The pipeline has to do two things in your GitHub repository: **read the code**, and **hear about every push** so it can start on its own. Older setups did this with a personal access token pasted into AWS: a long-lived secret that could read every repository you can. A **CodeConnections connection** replaces that:
- AWS never stores a GitHub password or token you created. GitHub issues access to an app, the **AWS Connector for GitHub**, which you install on your account.
- You choose which repositories the app can see (here, only your fork of `aws-security-labs`).
- It's revocable from either side: uninstall the app in GitHub, or delete the connection in AWS.
- In AWS it's a resource with an ARN, so IAM decides who may use it: only the pipeline's role has `UseConnection` on it.

### How it's set up
1. **Terraform creates the connection** (`terraform/source.tf`). It starts as **Pending**: AWS can't sign in to GitHub on your behalf.
2. **A person completes the handshake once in the console** (steps in [click-through guide](guide/click-through.md#2-connect-github)). GitHub asks you to install the AWS Connector app and pick repositories; then the status is **Available**.
3. **The pipeline uses it.** The Source action names the connection, the repository and the branch. A V2 pipeline **trigger** starts a run on every push to the branch that changes this lab's `app/` folder.

```
your laptop --git push--> GitHub (your fork) --push event--> AWS Connector app --> CodeConnections --> CodePipeline starts
                                             <--read code (zip of that commit)--
```

The handshake is the one step in the whole pipeline that has to be done by a person, and that's deliberate.

## Services
| The question | Service | What it does here |
|---|---|---|
| Where does a release start? | **GitHub + AWS CodeConnections** | A push to the branch starts the pipeline; the commit ID follows the release all the way to production |
| What does the build install? | **AWS CodeArtifact** | Halcyon's `claims` repository, with `pypi-store` caching the public PyPI index upstream |
| Does it work? | **AWS CodeBuild** | Installs through CodeArtifact, runs the tests, publishes a test report, packages the revision |
| Who carries it? | **AWS CodePipeline** (V2) | Source → Build → Staging → manual approval → Production, with a customer managed KMS key on every artifact |
| How does it get onto a server? | **AWS CodeDeploy** | Installs the revision on the staging server, then on the production server; a failed health check rolls it back |
| Who may deploy to production? | **IAM** cross-account role | Production trusts exactly one principal, the pipeline's role, and that role can only deploy one application |
| Why did the build fail? | EventBridge + Lambda + **Amazon Bedrock** | Code summarises the failed build log; a model explains it (see the note below) |

Reused: AWS KMS, Amazon S3, Amazon EC2, AWS Systems Manager, CloudWatch Logs, AWS CloudTrail.

## What you build
| Account | What's in it |
|---|---|
| **Tooling** (use a dedicated account; the recorded run used the Organization's management account, see the note below) | The GitHub connection, CodeArtifact domain + 2 repositories, the CodeBuild project and report group, the pipeline and its role, the KMS key + artifact bucket, the staging server + CodeDeploy, the build explainer |
| **Production** | The production server + CodeDeploy, and one IAM role, `halcyon-trk201-pipeline-deploy`, the only way the pipeline can act here |

> [!NOTE]
> **Why the recorded run's pipeline sat in the management account.** The plan was a member account as tooling. That account's CodeBuild quotas were all **0** (a new-account hold), so the increase request became a support case. To record the same day, the pipeline moved to the management account, which allowed 15 builds. AWS advises keeping workloads out of the management account: in your Organization, give the pipeline its own tooling account. Nothing else changes: production still trusts only the pipeline's role.

Each server is a `t3.micro` with **no inbound ports**: the CodeDeploy agent pulls revisions, and checks run through Systems Manager.

## Before you start
- Terraform ≥ 1.9, Python 3 with **boto3**, and a GitHub account.
- **Two AWS accounts** in an Organization, and credentials that can assume a role in each (`admin_role_name`, default `OrganizationAccountAccessRole`).
- **Fork this repository** on GitHub and create a branch for the demo (default `trk201-pipeline-demo`), so test commits stay off `main`.
- **Check CodeBuild's quota in the tooling account first.** New accounts can have every *Concurrently running builds* quota at **0**, and then every build fails with *"Cannot have more than 0 builds in queue"*. **Service Quotas → AWS CodeBuild → Concurrently running builds for Linux/Small environment** must be at least 1; request 2 if it isn't. The lab hit this on 2026-12-16.
- Optional: Bedrock quota for the build explainer (Amazon Nova Lite).

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # your two account IDs and your fork
terraform init
terraform apply                                # ~3 minutes
```
Then **complete the GitHub handshake** ([click-through guide, step 2](guide/click-through.md#2-connect-github)) and push a change under `app/` to your demo branch.

## Prove it
```bash
python scripts/lab.py status        # the run, stage by stage
python scripts/lab.py approve "Staging serves 1.0.0; release it"
python scripts/lab.py version       # what staging and production serve
python scripts/lab.py simulate      # what the production deploy role can and can't do
python scripts/lab.py intruder      # anyone else trying that role
python scripts/lab.py prodtrail     # who made the deployments in production (CloudTrail)
```
`python scripts/lab.py evidence NAME <command>` saves any of them to `evidence/NAME.txt`.

Tested on 2026-12-16 in us-east-1:

| Check | Result |
|---|---|
| Connection | `halcyon-trk201-github: AVAILABLE` after the console handshake |
| Push starts the run | trigger `WebhookV2`, commit `305cd01` "Claims API 1.0.0" |
| Packages through CodeArtifact | `pytest 8.3.4`, `pluggy 1.7.0`, `iniconfig 2.3.1` in `claims`, cached in `pypi-store` |
| Tests | report SUCCEEDED: 3 of 3 |
| Staging | deployment `d-NKETRHJEN` succeeded; staging serves `{"version": "1.0.0"}` |
| Approval | Succeeded, with who approved and the summary |
| Production | deployment `d-QJPGFGC4B` succeeded; production serves 1.0.0 |
| Who deployed in production | CloudTrail: `CreateDeployment` by `assumed-role/halcyon-trk201-pipeline-deploy`, invoked by `codepipeline.amazonaws.com` |
| **Stress 1: a bad commit** | 1.1.0 loosened claim-ID validation to `.+`. `test_bad_claim_id_is_rejected` failed (`assert 404 == 400`, 1 failed, 2 passed); the run stopped at Build; **production stayed on 1.0.0** |
| **Stress 2: someone else tries the door** | an admin user in the tooling account and an admin role in another member account: both `not authorized to perform: sts:AssumeRole` |
| **Stress 3: what the door allows** | simulator: `CreateDeployment` on the claims API allowed; another app, `ec2:TerminateInstances`, `iam:CreateUser`, `s3:DeleteBucket`, `ssm:SendCommand`, `lambda:UpdateFunctionCode` all `implicitDeny` |
| The gate holds | the fixed 1.1.0 (`PRT-123456` partner references, with a test) reached staging; **production stayed on 1.0.0 until the approval**, then served 1.1.0 (`d-GMF6YQKEN`) |
| AI build explainer | code summary named the failed test and the assertion; the model call returned `ThrottlingException` (the test account's Bedrock quota was 0) |

**Run again on 2026-12-25** from an empty state, for the guide's screenshots: 58 resources created, the same checks with the same results (1.0.0 released with 3 of 3 tests, the bad commit stopped at Build, the fixed 1.1.0 released after approval with 4 of 4 tests), then 58 destroyed.

### Try the stress test yourself
1. On your demo branch, change `CLAIM_ID` in `app/claims_api/server.py` to `re.compile(r".+")` and bump `VERSION`. Push. The build fails on `test_bad_claim_id_is_rejected`; production doesn't change.
2. Fix it properly, for example `re.compile(r"^(CLM-\d{4}|PRT-\d{6})$")` with a test for a partner reference, and push. Staging updates; production waits for your approval.

## Troubleshooting
| Symptom | Cause and fix |
|---|---|
| Build fails at once: *"Cannot have more than 0 builds in queue for the account"* | The account's CodeBuild concurrency quota is 0. Service Quotas → AWS CodeBuild → *Concurrently running builds for Linux/Small* → request 2 |
| Build passes tests, then fails in UPLOAD_ARTIFACTS: *not authorized to perform: codebuild:CreateReportGroup* | The build role needs `CreateReportGroup` on the report group even when it already exists (fixed in `build.tf`) |
| Pushing a brand-new branch doesn't start the pipeline | On 2026-12-16 the push that created the branch didn't fire the file-path trigger; on 2026-12-25 the first push after creating the branch did. If nothing starts, push one more change under `app/` |
| The pipeline's **Triggers** tab is empty | It lists EventBridge triggers only. The push trigger is under **Edit → Edit: Git Triggers** |
| CodeDeploy waits for instances; `codedeploy-agent` inactive | The agent install was killed for lack of memory on a 0.5 GB `t3.nano`; the lab uses `t3.micro` and adds 1 GB of swap |
| The source stage fails right after `terraform apply` | Expected: the connection is still **Pending** until you finish the handshake |
| Switch role says *"The selected session doesn't have permission"* | You're signed in as root, which can't switch roles. Use an IAM or Identity Center user |
| `terraform destroy`: *"can't delete this repository because it's being used as an upstream"* | A CodeArtifact timing race; the lab waits 20 s between the two repositories. If you still see it, run `destroy` again |

## Clean up
```bash
cd terraform && terraform destroy
```
The KMS key waits 7 days before deletion and isn't charged while it waits. Delete the demo branch on GitHub, and uninstall the AWS Connector app (or remove the repository from it) if you won't use it again.
