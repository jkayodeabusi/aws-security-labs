# AWS-TRK2.01 · Building a Secure CI/CD Pipeline on AWS: CodePipeline, CodeBuild, CodeDeploy and CodeArtifact across accounts

**Solution report** · status: built, tested and torn down on 2026-12-16 · every check passed; the model's build explanation not shown (Bedrock quota 0)

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | the Head of Engineering. Inner shape: three drafts, each tested against one rule until the third passes |
| **The problem** | releases are a zip file copied to a server by hand: no tests on the path, no record of who shipped what, and anyone with server access can change production |
| **What must stay true** | a change reaches production only from a commit, through tests and a human approval, and nothing else can deploy to production |
| **Track and tags** | Track 2 · Block D (Ship It) · DevOps + AI |

---

## 1. The business scenario

Halcyon's claims-status API tells brokers and customers where a claim stands. A developer builds a zip on a laptop and copies it to the server. Last quarter a release went out with a failing test nobody ran, and nobody could say which commit was live. The Head of Engineering sets one rule and asks for three designs to be tested against it:

> A change reaches production only from a commit, through tests and a human approval, and nothing else can deploy to production.

## 2. Three drafts

1. **Draft 1: the zip on the server (today).** Fails the rule on every count: no commit link, no tests, no approval, and anyone with server access is a deployer.
2. **Draft 2: a pipeline inside the production account.** Commit → build → test → deploy, all in one account. It passes "from a commit, through tests", but fails "nothing else can deploy": the pipeline, its build role and production share an account, so anyone who can edit the pipeline or its roles can change production directly.
3. **Draft 3: a tooling account with one door into production.** The pipeline, builds and artifacts live in a **tooling account**. Production holds one IAM role that trusts only the pipeline's role and can only deploy one application. A failing test stops the run; a person approves before production. **This is the design the lab builds.**

## 3. One release, step by step (draft 3)

1. **Source.** A developer pushes to GitHub. Through an **AWS CodeConnections** connection (the AWS Connector for GitHub app), the push starts the pipeline, and the commit ID travels with the release.
2. **Packages.** **CodeBuild** installs every dependency from Halcyon's **CodeArtifact** repository, which caches the public PyPI index upstream.
3. **Tests.** The build runs the tests and publishes a **test report**. A failing test fails the build, and the run stops there.
4. **Artifact.** The build packages a revision; **CodePipeline** stores it encrypted with a **customer managed KMS key** that production can decrypt.
5. **Staging.** **CodeDeploy** installs the revision on the staging server; a health check must pass or it rolls back.
6. **Approval.** A person reviews staging and approves; the approval records who and why.
7. **Production.** The pipeline assumes the **cross-account deploy role** in production and starts a CodeDeploy deployment there. CloudTrail in production shows the deployment was made by that role.
8. **The AI teammate.** When a build fails, code summarises the log (which test, which line) and a model explains it. The approval stays human.

## 4. Architecture

```mermaid
flowchart LR
  dev["Developer · git push"] --> gh["GitHub · your fork, demo branch"]
  subgraph tooling["Tooling account (recorded run: the management account) · us-east-1"]
    conn["① CodeConnections<br/>AWS Connector for GitHub"]
    cp["CodePipeline V2<br/>Source → Build → Staging → Approve → Production"]
    cb["② ③ CodeBuild<br/>tests + report"]
    ca["② CodeArtifact<br/>claims ← pypi-store ← PyPI"]
    kms["④ KMS key + S3 artifacts"]
    cdS["⑤ CodeDeploy → staging server"]
    ai["⑧ EventBridge → Lambda → Bedrock<br/>build explainer"]
  end
  subgraph prod["Production account · us-east-1"]
    role["⑦ pipeline-deploy role<br/>trusts only the pipeline"]
    cdP["CodeDeploy → production server"]
  end
  gh --> conn --> cp
  cp --> cb --> ca
  cb --> kms
  cp --> cdS
  cp -- "⑥ approval, then AssumeRole" --> role --> cdP
  cdP -. "reads artifact (KMS decrypt)" .-> kms
  cb -. "FAILED event" .-> ai
```

The release path (solid) and the failure path (dotted, to the explainer) are separate: the explainer can read build logs and call a model, and has no permission on the pipeline or production.

## 5. Every service and its job

| Service | Job here | Stops | The one setting | Role |
|---|---|---|---|---|
| **AWS CodeConnections** (GitHub) | Lets the pipeline read the repo and hear pushes, through an app you install, with no personal token stored in AWS | Long-lived tokens that can read every repo you own | Created **Pending**; a person completes the handshake once; only the pipeline role may `UseConnection` | taught |
| **AWS CodePipeline** (V2) | Moves one artifact from Source to Production and stops at the first failure | Releases that skip a step | Push trigger on the branch + file-path filter; artifact store with a customer managed key **by ARN** | taught |
| **AWS CodeBuild** | A throwaway build machine runs install, tests and packaging from `buildspec.yml` | Untested code moving on | Test report group; build fails on any failing test | taught |
| **AWS CodeArtifact** | Halcyon's package repository; caches PyPI upstream | Builds pulling straight from the public index with no record | `claims` repo with upstream `pypi-store` (external connection `public:pypi`) | taught |
| **AWS CodeDeploy** | Installs the revision on each server and runs the health check | A broken version staying live | `ValidateService` hook + automatic rollback on failure | taught |
| **AWS CodeCommit** | AWS's own Git host; the alternative source (back to general availability since November 2025) | — | — | decision |
| **IAM** cross-account role | The only door into production | Anyone else deploying to production | Trust policy names one principal: the pipeline role | reused |
| **AWS KMS** + **S3** | Encrypts and holds artifacts; production can decrypt | Artifacts readable by the wrong account | Key policy grants production `Decrypt` only | reused |
| **EC2** + **Systems Manager** | Staging and production servers, no inbound ports; checks run through SSM | Open SSH | IMDSv2 required; no ingress rules | reused |
| **Kiro / Amazon Q Developer** | Where AI writes code and buildspecs | — | Their output goes through the same pipeline: no exemption | AI |
| **EventBridge + Lambda + Bedrock** | Explains a failed build from a code-built summary | A failed build nobody understands | The summary comes from code; the model only explains it | AI |

## 6. Design rules (what people get wrong)

- **Cross-account deploys need a customer managed key, named by ARN.** The default `aws/s3` key can't be shared, and an alias only resolves in the account that made it. ([CodePipeline: cross-account](https://docs.aws.amazon.com/codepipeline/latest/userguide/pipelines-create-cross-account.html))
- **The console can't add a cross-account action;** you add it with `get-pipeline` / `update-pipeline` (or IaC). (same page)
- **A connection made by API or IaC starts Pending.** Only a person in the console can complete it. ([Update a pending connection](https://docs.aws.amazon.com/dtconsole/latest/userguide/connections-update.html))
- **A manual approval waits seven days,** then fails and the run stops. ([Approvals](https://docs.aws.amazon.com/codepipeline/latest/userguide/approvals.html))
- **New accounts can have CodeBuild concurrency at 0.** Every build then fails with "Cannot have more than 0 builds in queue". Check Service Quotas first. (Seen in this lab, 2026-12-16.)
- **The root user can't switch roles** into member accounts; use an IAM or Identity Center user. (Seen in this lab.)
- **A V2 trigger with a file-path filter didn't start on the push that created the branch;** the next push that changed `app/` did. (Seen in this lab.)

## 7. The AI features

- **AI writes code; the pipeline doesn't trust it more than a person.** Kiro or Q Developer can draft the buildspec and the tests, and their output goes through the same tests and the same approval.
- **The build explainer.** On a failed build, an EventBridge rule calls a Lambda. Code pulls the failing test names, the first error lines and the pytest result from the log; then Amazon Nova Lite explains them in three sentences. The code summary is always written; if the model call fails, the error is recorded, never hidden.

## 8. The stress test

1. **A commit with a failing test.** The build fails, the explainer runs, and production keeps serving the previous version.
2. **Someone other than the pipeline tries the production door.** An admin in the management account and an admin role in the tooling account each try to assume the production deploy role, and both are denied.
3. **What the door allows.** IAM's policy simulator: `CreateDeployment` on the claims API is allowed; another application, `ec2:TerminateInstances`, `iam:CreateUser`, `s3:DeleteBucket`, `ssm:SendCommand` and `lambda:UpdateFunctionCode` are all denied.

## 8b. What the test showed (2026-12-16, us-east-1)

| Exhibit | Result | File |
|---|---|---|
| A | Connection `AVAILABLE` after the console handshake | `A-connection.txt` |
| B | Run started by `WebhookV2` from commit `305cd01` "Claims API 1.0.0"; every stage Succeeded | `B-run-from-commit.txt`, `B2-release-1.0.0-complete.txt` |
| C | `pytest 8.3.4`, `pluggy 1.7.0`, `iniconfig 2.3.1` in `claims`, cached in `pypi-store` | `C-packages.txt` |
| D | Test report SUCCEEDED, 3 of 3 | `D-test-report.txt` |
| E | Staging deployment `d-NKETRHJEN`; staging serves 1.0.0 (production not yet serving) | `E-staging-serves.txt` |
| F | Approval Succeeded, approver and summary recorded | `F-approval.txt` |
| G | Production CloudTrail: `CreateDeployment` by `assumed-role/halcyon-trk201-pipeline-deploy`, invoked by `codepipeline.amazonaws.com` (both releases) | `G-production-deployed-by-role.txt` |
| H | Production deployment `d-QJPGFGC4B`; production serves 1.0.0 | `H-production-serves.txt` |
| I | Bad 1.1.0 (`CLAIM_ID = .+`): `test_bad_claim_id_is_rejected` failed, `assert 404 == 400`; run stopped at Build; production still 1.0.0 | `I1`–`I4` |
| J | Admin user in the tooling account and admin role in another member account: both denied `sts:AssumeRole` on the door | `J-intruders-denied.txt` |
| K | Simulator: `CreateDeployment` on the claims API allowed; 6 other actions `implicitDeny` | `K-door-simulator.txt` |
| L | Explainer: code summary named the failed test and assertion; model call `ThrottlingException` (quota 0) | `L-build-explainer.txt` |
| M | Fixed 1.1.0 (`PRT-123456` with a test) in staging; production held at 1.0.0 until approval, then 1.1.0 (`d-GMF6YQKEN`) | `M1`–`M3` |

**What went wrong on the way (and is now in the lab's troubleshooting):** the member account chosen as tooling had every CodeBuild concurrency quota at 0 (request became support case 179744099200026), so the recorded pipeline ran in the management account; the build role needed `codebuild:CreateReportGroup` even for an existing report group; the CodeDeploy agent install was killed on a 0.5 GB `t3.nano` (now `t3.micro` with swap); the push that created the branch didn't fire the trigger; CodeArtifact needed a pause between deleting the two repositories.

## 9. Build phases and their exhibits

| Phase | Builds | Deliverable | Exhibits |
|---|---|---|---|
| 1. Source | connection, demo branch, trigger | a push starts a run | A connection Available · B run started by the commit |
| 2. Build | CodeArtifact, CodeBuild, report group | tested, packaged revision | C packages from Halcyon's repo · D test report |
| 3. Staging | KMS key, artifact bucket, staging server, CodeDeploy | staging serves the commit | E staging deploy + version |
| 4. Production | approval, cross-account role, production CodeDeploy | production serves the approved commit | F approval record · G production deployment by the deploy role · H production version |
| 5. Stress test | failing commit, intruder test, simulator, the fix | the rule holds | I failed build, production unchanged · J intruders denied · K simulator table · M the gate holds production until approval |
| 6. AI teammate | explainer | failed build explained | L code summary (+ model explanation) |

## 10. What the lab contains

`labs/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.01-secure-cicd-pipeline/`: Terraform for both accounts, the claims API with tests, `buildspec.yml`, `appspec.yml`, the explainer, `scripts/lab.py`, a click-through guide (`guide/click-through.md`, screenshots pending) and COST.md. No paid gates: about $0.04 an hour (two `t3.micro`).

## 11. Still to decide or check

- **Tooling account:** the recorded run used the management account (member account's CodeBuild quota was 0). Say so on screen; recommend a dedicated tooling account.
- **Draft 2** is argued, not deployed: the evidence that it fails is that draft 3's door (J, K) is something draft 2 can't have inside one account.

## 12. Sources

- [Create a pipeline that uses resources from another AWS account](https://docs.aws.amazon.com/codepipeline/latest/userguide/pipelines-create-cross-account.html)
- [Update a pending connection](https://docs.aws.amazon.com/dtconsole/latest/userguide/connections-update.html)
- [Manual approvals in CodePipeline](https://docs.aws.amazon.com/codepipeline/latest/userguide/approvals.html)
- [CodePipeline pricing](https://aws.amazon.com/codepipeline/pricing/) · [CodeBuild pricing](https://aws.amazon.com/codebuild/pricing/) · [KMS pricing](https://aws.amazon.com/kms/pricing/) (check before quoting)
- [AWS CodeCommit returns to general availability](https://aws.amazon.com/blogs/devops/aws-codecommit-returns-to-general-availability)
- [CodeDeploy deployment configurations](https://docs.aws.amazon.com/codedeploy/latest/userguide/deployment-configurations.html)
