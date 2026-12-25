# AWS-TRK2.04 · Click-through guide: EKS vs ECS vs Lambda, a Secure AWS Application Platform

There are two ways through this lab, and both end in the same place:

- **Part A** runs it as code: Terraform builds the platform, and `scripts/lab.py` acts as the five teams.
- **Part B** finds the same objects in the AWS console and shows the setting that matters on each page.

Region: **US East (N. Virginia) us-east-1**. Each console step gives the click path first (search bar → service → left menu → page).

> **Screenshots:** captured 2026-12-25 from the lab's real objects, with account IDs and ARNs blurred. Your IDs and times will differ.

**The story in one line:** five teams, five kinds of work. Each gets the simplest place to run it, and all of them share one registry, one identity model and one set of refusals.

# Part A · The infrastructure-as-code run

Run Terraform in `terraform/`, and everything else from the lab folder.

### A1. Initialise, validate, plan
Put your own public address in `terraform.tfvars` and leave `enable_eks = false` for now. The plan should say **50 to add**.

![Terminal: terraform init and validate succeed](img/trk2-04-iac-01-init.png)
*Captured 2026-12.*

![Terminal: terraform plan listing 50 resources to add](img/trk2-04-iac-02-plan.png)
*Captured 2026-12.*

### A2. Apply
About three minutes, most of it the load balancer. The two ECS services exist now but can't start: their image hasn't been built yet. That's expected.

![Terminal: apply complete, 50 added](img/trk2-04-iac-03-apply.png)
*Captured 2026-12.*

### A3. Build the images
You don't need Docker. CodeBuild builds both images from `app/` and pushes them to Amazon ECR, and then the ECS services start.

![Terminal: the build succeeds and both ECS services are stable](img/trk2-04-iac-04-images.png)
*Captured 2026-12.*

### A4. The registry
`registry` pulls four public Python images through **your own** registry. Look at three things:

1. The repository didn't exist. The first pull created it.
2. It already has a clean-up rule, because it was made from a **template**.
3. The preview shows which tags the rule would remove: the two that aren't among the newest two.

![Terminal: four tags pulled through the cache; the rule would remove two](img/trk2-04-iac-05-registry.png)
*Captured 2026-12.*

> **What we got wrong first.** Our first rule said "keep two *images*", and the preview wanted to delete 14. A public tag is usually an index plus one image per processor type, so a tag is many images. Count **tags**, and always run the preview before you trust a rule.

### A5. Teams 1 and 2: two services that talk by name
`claims` asks the claims API for an estimate. The API asks `http://rates:8000`. There's no address anywhere: ECS **Service Connect** knows the name. `"from": "rates"` in the answer is the proof.

![Terminal: the claims API answers with a price that came from rates](img/trk2-04-iac-06-claims.png)
*Captured 2026-12.*

The last line asks a model on Amazon Bedrock to write a sentence. In the recording account it was throttled (quota 0), and the API answered with its own plain sentence instead of failing.

### A6. Team 3: work that arrives now and then
`receipts` drops a file in S3. The function starts, adds up the lines, writes the total, and stops.

![Terminal: the function writes a total of 1850.50 after 8.5 seconds](img/trk2-04-iac-07-receipts.png)
*Captured 2026-12.*

### A7. Open the cost gate: EKS
Set `enable_eks = true` and apply again: **26 more** resources. The control plane took almost 9 minutes, the two nodes 2 more. From here you pay by the hour.

![Terminal: the EKS cluster, node group, add-ons and pod identities are created](img/trk2-04-iac-08-eks-apply.png)
*Captured 2026-12.*

### A8. Team 4: a model they host themselves
`model` applies the files in `k8s/`: a namespace with strict rules, a job that copies the model to S3, and the model server.

![Terminal: the model is copied and the model server is ready after 62 seconds](img/trk2-04-iac-09-model.png)
*Captured 2026-12.*

Then ask the same question in both places.

![Terminal: the model on EKS answers; the Bedrock call is throttled and falls back](img/trk2-04-iac-10-ask.png)
*Captured 2026-12.*

### A9. Who can read the model?
This is the most important check in the lab. Three pods, the same command, the same bucket. Only the **service account** differs.

![Terminal: inference reads the file, reports is forbidden, default has no credentials](img/trk2-04-iac-11-identity.png)
*Captured 2026-12.*

### A10. Team 5: one command
`express up` runs one AWS CLI command with an image, a port and two roles. ECS makes the rest, including the HTTPS address.

![Terminal: the portal is steady after 3.5 minutes and answers with HTTPS](img/trk2-04-iac-12-express.png)
*Captured 2026-12.*

> **If the address "doesn't exist":** your router probably asked for the name before AWS had published it, and remembers the "no". Wait a few minutes, or try a phone on mobile data.

### A11. Stress test
Three things a hurried person might try. The platform refuses all three.

![Terminal: the privileged pod is refused, the stranger gets no connection, the replaced tag is rejected](img/trk2-04-iac-13-stress.png)
*Captured 2026-12.*

### A12. See it all, then clean up
![Terminal: every service on every platform](img/trk2-04-iac-14-status.png)
*Captured 2026-12.*

```bash
python scripts/lab.py cleanup          # the portal and the cached images: Terraform didn't make them
terraform -chdir=terraform destroy
```

![Terminal: cleanup, then destroy complete](img/trk2-04-iac-15-destroy.png)
*Captured 2026-12.*

# Part B · The same thing in the console

### Step 1. Where images are built: CodeBuild
**Search `CodeBuild` → left menu Build → Build projects → `halcyon-trk204-images`.** The list shows the latest build; open the project and choose **Build history** for its log.

The build runs on an AWS machine that disappears afterwards. Its role may push to these two repositories and nothing else.

![CodeBuild: the image build succeeded](img/trk2-04-step-01-codebuild.png)
*Captured 2026-12.*

*Matching code:* `aws_codebuild_project.images` in `registry.tf`.

### Step 2. One registry: Amazon ECR
**Search `Elastic Container Registry` → left menu Private registry → Repositories.**

Your own images have **immutable** tags: a tag that was tested can't be replaced. The cached public ones are mutable, because the cache refreshes them.

![ECR: two own repositories with immutable tags and two cached ones](img/trk2-04-step-02-ecr-repositories.png)
*Captured 2026-12.*

**Private registry → Features & Settings → Pull through cache.** The rule says: anything under this prefix comes from the ECR public gallery. To make one: **Add rule → Amazon ECR Public → a prefix → Create**.

![ECR pull through cache rule for the public gallery](img/trk2-04-step-02-pull-through-cache.png)
*Captured 2026-12.*

**Repository creation templates** decides what a new cached repository starts with.

![ECR repository creation template for the cache prefix](img/trk2-04-step-02-creation-template.png)
*Captured 2026-12.*

Open the cached `python` repository. Four tags, but **68 images**: that's why the rule counts tags.

![The cached python repository holds 68 images behind four tags](img/trk2-04-step-02-cached-images.png)
*Captured 2026-12.*

**Lifecycle policy** tab: rule 1 keeps the two newest tags, rule 2 removes untagged leftovers after a day. **Preview rules** shows what would go, without deleting anything.

![Lifecycle policy with two rules and the preview events](img/trk2-04-step-02-lifecycle.png)
*Captured 2026-12.*

*Matching code:* `registry.tf`.

### Step 3. Teams 1 and 2: Amazon ECS
**Search `Elastic Container Service` → Clusters → `halcyon-trk204` → Services.**

![ECS cluster with the claims and rates services running on Fargate](img/trk2-04-step-03-ecs-services.png)
*Captured 2026-12.*

Open `claims` → **Configuration and networking → Service Connect**. It's **turned on**, in the namespace `halcyon-trk204`, as **client side only**: it calls others and nobody calls it. Open `rates` to see the other side, with the name it answers to: `rates`, port 8000.

![ECS Service Connect settings for the claims service: turned on, client side only](img/trk2-04-step-03-service-connect.png)
*Captured 2026-12.*

In the task definition, look at **Task role**. `claims` has one, and it allows one model. `rates` has none, so there's nothing to steal.

*Matching code:* `ecs.tf`.

### Step 4. Team 3: AWS Lambda
**Search `Lambda` → Functions → `halcyon-trk204-receipts`.** The diagram at the top shows the **S3** trigger. The rule is under **Configuration → Triggers**.

![Lambda function with its S3 trigger](img/trk2-04-step-04-lambda-trigger.png)
*Captured 2026-12.*

*Matching code:* `lambda.tf`.

### Step 5. Team 4: Amazon EKS
**Search `Elastic Kubernetes Service` → Clusters → `halcyon-trk204`.**

![EKS cluster overview: active, 10 pods, 2 nodes](img/trk2-04-step-05-eks-cluster.png)
*Captured 2026-12.*

**Compute** shows the two servers you pay for, whether pods use them or not.

![EKS compute: two t3.medium nodes in one node group](img/trk2-04-step-05-eks-compute.png)
*Captured 2026-12.*

**Resources** shows what runs on them. You only see pods here if your console user has an access entry (`console_admin_arn` in the tfvars).

![EKS resources: pods, daemon sets, deployments and the finished job](img/trk2-04-step-05-eks-resources.png)
*Captured 2026-12.*

**Access → IAM access entries** is the list of who may use the cluster. Your console user gets `AmazonEKSAdminViewPolicy`: it can look, and not change.

![EKS access entries: who may enter the cluster, and with which policy](img/trk2-04-step-05-eks-access.png)
*Captured 2026-12.*

*Matching code:* `eks.tf`.

### Step 6. Which pod may do what: Pod Identity
**Access → Pod Identity associations.** Each row ties one **service account** in one namespace to one **IAM role**. `default` isn't in the list, and that's why its pod had no credentials in A9. To add one: **Create → the role → namespace → service account**.

![EKS Pod Identity associations: reports, inference and model-loader, each with its own role](img/trk2-04-step-06-pod-identity.png)
*Captured 2026-12.*

*Matching code:* `aws_eks_pod_identity_association.pod` in `eks.tf`.

### Step 7. Team 5: ECS Express Mode
**Search `Elastic Container Service` → left menu Express Mode.** The form asks for an image and two roles. The rest is optional.

![ECS Express Mode form: image and two roles](img/trk2-04-step-07-express-form.png)
*Captured 2026-12.*

While it starts, the ordinary service page tells you it was made with Express Mode and links to its own page.

![The Express service being created](img/trk2-04-step-07-express-starting.png)
*Captured 2026-12.*

Then it has an address with HTTPS.

![The running Express service](img/trk2-04-step-07-express-service.png)
*Captured 2026-12.*

**Resources** is the honest page: every object the one command created. They're ordinary AWS resources in your account, and you can open each one.

![Resources made by Express Mode, part 1](img/trk2-04-step-07-express-resources.png)
*Captured 2026-12.*

![Resources made by Express Mode, part 2](img/trk2-04-step-07-express-resources-2.png)
*Captured 2026-12.*

*Matching code:* the two roles in `ecs.tf`; the command is `express` in `scripts/lab.py`.

# Say it back
If you can answer these without looking, you can explain this lab:

1. Which team got Lambda, and what about their work made it the right choice?
2. How does `claims` find `rates` without an address?
3. Why did "keep two images" want to delete 14?
4. Three pods ran the same command. Why did they get three different answers?
5. What did the one Express Mode command create that you'd otherwise write yourself?
6. Data science got EKS. What do they pay that nobody else pays?
7. Someone pushes a new image under a tested tag. What happens?
