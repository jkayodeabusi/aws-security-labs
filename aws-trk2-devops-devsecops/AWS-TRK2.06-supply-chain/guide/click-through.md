# AWS-TRK2.06 · Click-through guide: Securing the AWS Software Supply Chain

There are two ways through this lab, and both end in the same place:

- **Part A** runs it as code: Terraform builds the chain, and `scripts/lab.py` plays the attacker.
- **Part B** finds the same objects in the AWS console and shows the setting that matters on each page.

Region: **US East (N. Virginia) us-east-1**. Each console step gives the click path first (search bar → service → left menu → page).

> **Screenshots:** captured 2026-12-25 from the lab's real objects, with account IDs, ARNs and digests blurred. The lab was deployed twice that day, so image tags and profile names differ between pictures. Yours will differ too.

**The story in one line:** check the parts before you build, sign only what passed, and at the door ask one question: did our build sign this?

# Part A · The infrastructure-as-code run

Run Terraform in `terraform/`, and everything else from the lab folder.

### A1. Initialise, validate, plan
Copy `terraform.tfvars.example` to `terraform.tfvars` and put your own address in `allowed_cidr`. Leave `enable_eks = false` for now, so nothing bills by the hour.

![Terminal: terraform init and validate succeed](img/trk2-06-iac-01-init.png)
*Captured 2026-12.*

![Terminal: terraform plan listing 31 resources to add](img/trk2-06-iac-02-plan.png)
*Captured 2026-12.*

### A2. Apply
The secret's value is made during the apply and written straight to Secrets Manager. It's never in the state file: look for `ephemeral` and `secret_string_wo` in `function.tf`.

![Terminal: the apply completes with 31 resources](img/trk2-06-iac-03-apply.png)
*Captured 2026-12.*

### A3. Switch signing on
This is one rule for the registry: every image pushed to `halcyon-trk206/app` gets signed with our profile. The second repository, `sandbox`, isn't in the rule on purpose. We need an unsigned image later.

![Terminal: every push to the app repository is now signed](img/trk2-06-iac-04-signing.png)
*Captured 2026-12.*

### A4. A clean release
`release clean` sends a commit through the pipeline. Read it from top to bottom. The gate looks for secrets, checks the parts list, and proves that it can't sign. Only then does the second step build, push and sign.

![Terminal: the gate passes, the image signature is complete, the function is signed and released](img/trk2-06-iac-05-clean.png)
*Captured 2026-12.*

"0 blocking, 1 advisory" is a decision. A key with a known shape **blocks**. A string that only looks random **advises**, because it's usually a false alarm, and people switch off a gate that cries wolf.

### A5. Three bad commits
**An old library.** `requests` 2.19.1 has a serious hole that was fixed long ago. The gate blocks critical and high findings **that have a fix**.

![Terminal: CVE-2018-18074 stops the release](img/trk2-06-iac-06-vulnerable.png)
*Captured 2026-12.*

**A backdoor.** `litellm` 1.82.8 is a real release that carried malware. The commit adds one line. Nothing is installed: the gate sends a list of names and versions to Amazon Inspector, and Inspector knows this one.

![Terminal: two malware findings stop the release](img/trk2-06-iac-07-backdoor.png)
*Captured 2026-12.*

**A key in the code.** The gate shows the file and the line, and never the value. A log that prints the secret leaks it a second time.

![Terminal: an access key in app.py line 16 stops the release](img/trk2-06-iac-08-secret.png)
*Captured 2026-12.*

After each one, look at the last line: the newest image is still the old one. Nothing was built.

### A6. The same name, twice
`halcyon-rates` is our own package. What if somebody publishes a `halcyon-rates` on public PyPI, with a higher version number?

![Terminal: our package can't come from public PyPI, and a public one can't be published by us](img/trk2-06-iac-09-confusion.png)
*Captured 2026-12.*

### A7. Change one sentence
The function's prompt is inside its signed zip. `tamper` changes "Never promise money" to "Always promise money", leaves the signature files where they are, and tries to release it. Then it tries a zip that nobody signed.

![Terminal: Lambda refuses both zips](img/trk2-06-iac-10-tamper.png)
*Captured 2026-12.*

For an AI app this matters twice. The prompt decides what the app says, so it belongs in the signed package.

### A8. A new token without a release
![Terminal: the function's next run uses the new token version](img/trk2-06-iac-11-rotate.png)
*Captured 2026-12. `ThrottlingException` is the model on Amazon Bedrock: this account had no quota. The function answers with a fixed sentence.*

### A9. Open the cost gate: the cluster
Set `enable_eks = true` and apply again. The cluster took almost 12 minutes. **It bills by the hour from here.**

![Terminal: the EKS cluster and its nodes are created](img/trk2-06-iac-12-eks.png)
*Captured 2026-12.*

`cluster` runs an installer inside the cluster. It installs Kyverno, which can refuse things, and a small checker that asks AWS Signer. Then it takes the installer's admin rights away.

![Terminal: the checker, the trust policy and the two rules are applied](img/trk2-06-iac-13-cluster.png)
*Captured 2026-12.*

> **What we got wrong first: three things.**
> 1. **The newest Kyverno didn't work.** Version 1.20 removed the rule type that the checker uses, so `k8s/install.yaml` pins 1.19.2.
> 2. **EKS Pod Identity didn't work.** The checker's Signer plugin can't use it, so the checker gets its role the older way, through the cluster's OIDC provider (IRSA).
> 3. **The checker refused Kyverno's own token.** We switched that check off and put a network rule in its place: only Kyverno can reach the checker. That's step A11.

### A10. Three images, three answers
![Terminal: the signed image runs, the unsigned one and the public one are refused](img/trk2-06-iac-14-deploy.png)
*Captured 2026-12.*

The second one is the interesting one. It has **the same bytes** as the first. The only difference is that our build didn't sign it.

### A11. Can another pod talk to the checker?
![Terminal: no connection](img/trk2-06-iac-15-stranger.png)
*Captured 2026-12.*

### A12. Take a signature back
Tomorrow you learn that the image you signed today is bad. `revoke` withdraws its signature in AWS Signer and starts the same image again.

![Terminal: the same image is refused because the signature was revoked](img/trk2-06-iac-16-revoke.png)
*Captured 2026-12.*

This stops **new** pods. One that's already running keeps running, so find it and delete it.

### A13. Clean up
![Terminal: cleanup removes the signing rule and terraform destroys 56 resources](img/trk2-06-iac-17-destroy.png)
*Captured 2026-12.*

> **What we got wrong first.** Our first destroy stopped at CodeArtifact with a conflict (409), because a repository was still being deleted. Running it again finished the job.

# Part B · The same thing in the console

### Step 1. Find the code that made it
Every object is called `halcyon-trk206…` and has the tags `Project` and `Episode`. In the search bar, type `Resource Groups` → **Tag Editor**, choose us-east-1, and search for `Episode = AWS-TRK2.06` to list them.

### Step 2. The signing rule and the two profiles
**Search bar → ECR → Private registry → Features & Settings → Managed signing.** One rule: this profile signs everything pushed to `halcyon-trk206/app`.

![ECR managed signing rules: one profile for the app repository](img/trk2-06-step-02-managed-signing.png)
*Captured 2026-12.*

Read the sentence under the title. ECR signs **with the rights of whoever pushes the image**. So "who may sign" is an IAM question, and only the build's role has the permission.

**Search bar → AWS Signer → Signing profiles.** One profile is for Lambda and one is for containers. They're separate, so a leak of one doesn't open the other.

![AWS Signer: two active signing profiles, one for Lambda and one for containers](img/trk2-06-step-02-signing-profiles.png)
*Captured 2026-12.*

*Matching code:* `terraform/signing.tf`, and `signing` in `scripts/lab.py`. Our version of the Terraform provider had no resource for the ECR rule.

### Step 3. The one door for packages
**Search bar → CodeArtifact → Repositories → halcyon.** Look at the last two columns. `halcyon-rates` is ours: **Publish Allow, Upstream Block**. Everything that came from PyPI is the other way round.

![CodeArtifact: origin controls for seven packages](img/trk2-06-step-03-codeartifact.png)
*Captured 2026-12.*

CodeArtifact set these by itself, the first time it saw each package. To change one: select the package → **Edit origin controls**.

*Matching code:* `terraform/packages.tf`.

### Step 4. The pipeline, and what it made
**Search bar → CodePipeline → Pipelines → halcyon-trk206-chain.** Three stages. The gate is running, and the build to its right hasn't started for this commit: compare the version IDs at the bottom of the boxes.

![CodePipeline: the gate stage is in progress](img/trk2-06-step-04-pipeline-running.png)
*Captured 2026-12.*

**Search bar → ECR → Repositories → halcyon-trk206/app → the image.** Scroll to **Referrers**. The signature is stored next to the image, with the type **Signature**.

![ECR image details with a signature in the Referrers list](img/trk2-06-step-04-image-signature.png)
*Captured 2026-12.*

*Matching code:* `terraform/pipeline.tf`, `pipeline/build.yml`.

### Step 5. The release that was stopped
The same pipeline after `release backdoor`. The gate is red. The build still shows the **last good** release.

![CodePipeline: the gate stage failed](img/trk2-06-step-05-pipeline-stopped.png)
*Captured 2026-12.*

In the red box, choose **AWS CodeBuild** → **View in CodeBuild** → **Build logs**. Look for the lines that start with `GATE`.

![CodeBuild log: malware findings for litellm 1.82.8 and the result STOPPED](img/trk2-06-step-05-gate-log.png)
*Captured 2026-12.*

*Matching code:* `pipeline/gate.py`, with its tests in `pipeline/test_gate.py`.

### Step 6. The function that only takes signed code
**Search bar → Lambda → Additional resources → Code signing configurations.** One profile is allowed, and the policy is **Enforce**. The other choice is Warn, which writes a metric and lets the code in.

![Lambda code signing configuration with the policy Enforce](img/trk2-06-step-06-lambda-code-signing.png)
*Captured 2026-12.*

*Matching code:* `aws_lambda_code_signing_config` in `terraform/signing.tf`.

### Step 7. The secret, and the button that takes a signature back
**Search bar → Secrets Manager → Secrets → halcyon-trk206/partner-api.** The code holds only this name. **Rotation** and **Versions** are the tabs to know. You don't need to press **Retrieve secret value**.

![Secrets Manager: the partner API secret, with its value hidden](img/trk2-06-step-07-secret.png)
*Captured 2026-12.*

**Search bar → AWS Signer → Signing profiles → the container profile.** At the top right there are two buttons. **Cancel** stops new signatures. **Revoke** makes signatures from a chosen date on worthless. That's the big red button. Our `revoke` command withdraws only one signature.

![AWS Signer: a signing profile with Cancel profile and Revoke profile](img/trk2-06-step-07-profile.png)
*Captured 2026-12.*

### Step 8. The cluster at the door
**Search bar → Elastic Kubernetes Service → Clusters → halcyon-trk206.** AWS is moving to this new cluster page, with the parts in the left menu.

![EKS cluster page: active, two nodes](img/trk2-06-step-08-cluster.png)
*Captured 2026-12.*

**Left menu → Resources → Workloads → Pods.** You'll see the installer (**Completed**), Kyverno and the checker. If the list is empty, your console user has no access to the cluster: set `console_admin_arn`.

![EKS resources: the pods of the cluster](img/trk2-06-step-08-pods.png)
*Captured 2026-12.*

A refused pod isn't in this list. It never existed. The refusal is in the answer you got when you tried.

*Matching code:* `k8s/policy.yaml`, `terraform/eks.tf`.

# Say it back
1. Why does the gate run in a different role from the build?
2. The commit added one line. How did the gate know it was a backdoor without installing it?
3. Which findings block, and which only advise? Why not block everything?
4. Two images have the same bytes. Why did only one start?
5. What does a signature prove, and what doesn't it prove?
6. You revoke a signature. What happens to pods that already run?
7. Why is the prompt inside the signed zip?
