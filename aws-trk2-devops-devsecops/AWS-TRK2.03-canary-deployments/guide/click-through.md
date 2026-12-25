# AWS-TRK2.03 · Click-through guide: Canary Deployments on AWS for EC2, Containers and Lambda

There are two ways through this lab, and both end in the same place:

- **Part A** runs it as code: Terraform builds it, and `scripts/lab.py` makes the releases.
- **Part B** finds the same objects in the AWS console, shows the settings that matter, and shows what a rollback looks like there.

Region: **US East (N. Virginia) us-east-1**. Each console step gives the click path first (search bar → service → left menu → page).

> **Screenshots:** captured 2026-12-25 from the lab's real objects, with account IDs and ARNs blurred. Your IDs, times and exact percentages will differ.

**The story in one line:** release 2.0.0 passes its health check and then fails every hail claim. Release 2.0.1 is the fix. You send both to each runtime and watch what happens to the first 10% of customers.

# Part A · The infrastructure-as-code run

Run Terraform in `terraform/`, and everything else from the lab folder.

### A1. Initialise, validate, plan
Put your own public address in `terraform.tfvars` first. The plan should say **78 to add, 0 to change, 0 to destroy**.

![Terminal: terraform init and validate succeed](img/trk2-03-iac-01-init.png)
*Captured 2026-12.*

![Terminal: terraform plan listing 78 resources to add](img/trk2-03-iac-02-plan.png)
*Captured 2026-12.*

### A2. Apply
Most of the wait is the Elastic Beanstalk environment. Then `status` asks each runtime what it serves. Everything should be on **1.0.0**, with three alarms **OK**.

![Terminal: apply complete, 78 added](img/trk2-03-iac-03-apply.png)
*Captured 2026-12.*

![Terminal: function, servers and Beanstalk on release 1.0.0, containers still starting with a 503, three alarms OK](img/trk2-03-iac-04-status.png)
*Captured 2026-12. This check ran straight after the apply: containers answer `503` until their first task is healthy. Wait a minute and run it again; every line should say `1.0.0` before you go on.*

### A3. Start the golden image now
`golden` starts EC2 Image Builder and waits. It takes a while, so leave it in its own terminal and carry on. The servers in A6 need it.

![Terminal: the image build going through building, testing and available](img/trk2-03-iac-05-golden.png)
*Captured 2026-12.*

### A4. Lambda: the bad release, then the good one
`release function bad` publishes version 2 and asks CodeDeploy to move the `live` alias. Read each line from left to right: what customers got in the last 20 seconds, the alarm, and what CodeDeploy is doing. The alarm fires after about two minutes. CodeDeploy stops the release and starts a rollback. The other 90% never saw version 2.

![Terminal: 10 percent on version 2, some failures, the alarm fires, CodeDeploy stops and rolls back](img/trk2-03-iac-06-function-bad.png)
*Captured 2026-12.*

The fix goes the same way: 10% for three minutes, no alarm, then everyone.

![Terminal: version 3 takes 10 percent, then 100 percent](img/trk2-03-iac-07-function-good.png)
*Captured 2026-12.*

### A5. Containers: the same two releases
ECS starts two new tasks beside the old ones, then moves 10% of the load balancer's traffic.

![Terminal: ECS shifts 10 percent, the alarm fires at 3:08 and ECS rolls back](img/trk2-03-iac-08-containers-bad.png)
*Captured 2026-12.*

> **Look at the clock.** The alarm fired **3 minutes 8 seconds** into this watch, and the canary lasts 3 minutes. Load balancer metrics reach CloudWatch a minute or two late, so a short canary can end before its alarm has the data. In production, make the canary clearly longer than the metric delay plus the alarm period: 10 minutes is a sensible start.
>
> The alarm then stayed in `ALARM` for 9 minutes, long after the errors stopped. A new release can't start until it's OK again, so `lab.py` waits for it.

![Terminal: release 2.0.1 takes 10 percent, bakes and completes](img/trk2-03-iac-09-containers-good.png)
*Captured 2026-12.*

### A6. Servers: one of four, then a pause
This release uses the golden image. The instance refresh adds one new server (25%), stops at a **checkpoint** for three minutes, and only then replaces the rest.

![Terminal: one server on 2.0.0, the alarm fires at the checkpoint and the refresh rolls back](img/trk2-03-iac-10-servers-bad.png)
*Captured 2026-12.*

![Terminal: the refresh passes the checkpoint and finishes on 2.0.1](img/trk2-03-iac-11-servers-good.png)
*Captured 2026-12.*

One server out of four is about 25% of customers, not 10%. That's the price of a canary made of whole servers.

### A7. Elastic Beanstalk: no alarm to set
Beanstalk decides from its own enhanced health, not from your alarm. It did roll the bad release back, but **12 minutes after the traffic moved**, although the evaluation time was set to 5. The environment's health kept moving between Ok, Warning and Degraded, and the deployment only failed when Beanstalk gave up on it.

![Terminal: health moves between Warning and Degraded for 12 minutes before the rollback](img/trk2-03-iac-12-beanstalk-bad.png)
*Captured 2026-12.*

![Terminal: release 2.0.1 passes the evaluation and completes](img/trk2-03-iac-13-beanstalk-good.png)
*Captured 2026-12.*

> **Look at the line where it switches.** For part of one reading, 65 of 241 requests were answered by the load balancer with an error. This environment runs a single server, and the hand-over left a gap. Run at least two in production.

### A8. The prompt gets a canary too
A prompt change is a release. `prompt good` puts prompt v2 (on another model) behind a **5%** split, and `split` asks for 1,000 claims to measure it. The split is by claim ID, so the same claim always gets the same prompt.

![Terminal: 947 claims on prompt v1 and 53 on v2; the same claim always gets the same one](img/trk2-03-iac-14-prompt-good.png)
*Captured 2026-12.*

`prompt bad` sends out a prompt that lost its placeholders in an edit. The same alarm that guards the code stops it, and AppConfig puts the previous version back. The split afterwards is the same as before.

![Terminal: failures start, the alarm fires, AppConfig rolls back, and the split returns to 947 and 53](img/trk2-03-iac-15-prompt-bad.png)
*Captured 2026-12.*

### A9. The AI teammate recommends, the alarm decides
`advise` has code read the alarm's history and give a verdict. A model may add two sentences. It can't start or stop anything. In the recording account the model call is throttled (Bedrock quota 0), and nothing else changes.

![Terminal: the code verdict says roll back; the model call was throttled](img/trk2-03-iac-16-advise.png)
*Captured 2026-12.*

### A10. Read the history, then clean up
`history` lists every release and why it stopped.

![Terminal: each runtime's deployments with their status and reason](img/trk2-03-iac-17-history.png)
*Captured 2026-12.*

```bash
python scripts/lab.py cleanup
terraform -chdir=terraform destroy
```

![Terminal: cleanup, then destroy complete](img/trk2-03-iac-18-destroy.png)
*Captured 2026-12.*

# Part B · The same thing in the console

### Step 1. The judge: three CloudWatch alarms
**Search `CloudWatch` → left menu Alarms → All alarms.**

Each alarm counts failed customer requests in one minute, and goes to `ALARM` at **3 or more**. To make one: **Create alarm → Select metric →** Lambda → *By Resource* → `Errors` for `halcyon-trk203-estimate:live`, or ApplicationELB → *Per AppELB, per TG Metrics* → `HTTPCode_Target_5XX_Count`. Choose **Sum**, **1 minute**, **Greater/Equal 3**, and under *Additional configuration* treat missing data as **good (not breaching threshold)**: no errors means no data.

![CloudWatch alarms list with the lab's three alarms](img/trk2-03-step-02-alarms.png)
*Captured 2026-12.*

*Matching code:* `aws_cloudwatch_metric_alarm` in `functions.tf`, `containers.tf` and `servers.tf`.

### Step 2. Lambda: CodeDeploy moves the alias
**Search `CodeDeploy` → left menu Deploy → Applications → `halcyon-trk203-estimate-fn` → deployment group `live`.**

Three settings make this safe: the **deployment configuration** (10% for 3 minutes), the **alarm**, and **Rollback enabled: True**. An alarm with rollback switched off only stops the release halfway.

![CodeDeploy deployment group: blue/green, the 10 percent configuration, rollback enabled and the alarm attached](img/trk2-03-step-03-codedeploy-group.png)
*Captured 2026-12.*

While a release runs, **Deployments →** the deployment ID shows the split.

![CodeDeploy deployment in progress with 10 percent of traffic on the new version](img/trk2-03-step-03-codedeploy-10pct.png)
*Captured 2026-12.*

The same split is on the function: **Search `Lambda` → Functions → `halcyon-trk203-estimate` → Aliases → `live`**.

![Lambda alias live sending 90 percent to version 1 and 10 percent to version 2](img/trk2-03-step-03-alias-weights.png)
*Captured 2026-12.*

When the alarm fires, the deployment says **Stopped** and names the reason.

![CodeDeploy deployment stopped by the alarm and rolled back](img/trk2-03-step-03-codedeploy-rolled-back.png)
*Captured 2026-12.*

Scroll down on the deployment group for the full story: the bad release **Stopped**, the **CodeDeploy rollback**, and the fix **Succeeded**.

![Deployment history: stopped, rolled back, succeeded](img/trk2-03-step-03-codedeploy-history.png)
*Captured 2026-12.*

*Matching code:* `aws_codedeploy_deployment_config`, `aws_codedeploy_deployment_group` in `functions.tf`.

### Step 3. Containers: ECS shifts its own traffic
**Search `ECS` → Clusters → `halcyon-trk203` → Services → `estimate` → Deployments.**

New tasks start first (**Scaling up green tasks**). Customers aren't on them yet.

![ECS deployment timeline: scaling up green tasks](img/trk2-03-step-04-ecs-scaling.png)
*Captured 2026-12.*

Then the bar moves to **Green 10%, Blue 90%**, with a 3-minute bake. The **Monitoring** panel on the right shows the alarm and the circuit breaker. They catch different things: the circuit breaker catches tasks that can't start, and the alarm catches tasks that start and then fail customers.

![ECS production traffic shift: green 10 percent, blue 90 percent](img/trk2-03-step-04-ecs-10pct.png)
*Captured 2026-12.*

The bad release: **Rollback complete · Service deployment rolled back because of one or more active alarms.**

![ECS deployment rolled back because of an active alarm](img/trk2-03-step-04-ecs-rolled-back.png)
*Captured 2026-12.*

This is the alarm that did it, in **CloudWatch → Alarms → `halcyon-trk203-containers-5xx`**. It adds the errors from **both** target groups, because either one can be the new one.

![The containers alarm in the ALARM state with the error count rising over the threshold](img/trk2-03-step-04-alarm-fired.png)
*Captured 2026-12.*

The fix: 100% on the new tasks, then a short bake with both versions still up.

![ECS deployment of the fix in its final bake time, all alarms OK](img/trk2-03-step-04-ecs-good.png)
*Captured 2026-12.*

To set this up by hand: **Update service → Deployment options → Deployment strategy: Canary**, canary percent **10**, canary bake time **3**, then under *Deployment failure detection* tick **Use the Amazon ECS deployment circuit breaker** and **Use CloudWatch alarm(s)**, both with **Rollback on failures**. A canary also needs a second target group and a listener rule, chosen in the *Load balancing* section.

*Matching code:* `aws_ecs_service.estimate` in `containers.tf`.

### Step 4. Servers: the golden image, then an instance refresh
**Search `EC2 Image Builder` → left menu Image pipelines → `halcyon-trk203-golden`.**

The recipe is Amazon Linux 2023, plus the latest updates, plus the app. Image Builder starts a server from the result and runs a real estimate on it before the image counts as available.

![Image Builder pipeline with its output image](img/trk2-03-step-05-image-pipeline.png)
*Captured 2026-12.*

![The finished golden image, available](img/trk2-03-step-05-image-available.png)
*Captured 2026-12.*

**Search `EC2` → left menu Auto Scaling Groups → `halcyon-trk203-servers`.** The launch template version is a **number**. Automatic rollback isn't available when it's `$Latest` or `$Default`, because there'd be no fixed version to go back to.

![Auto Scaling group details with launch template version 1 and four servers](img/trk2-03-step-05-asg-details.png)
*Captured 2026-12.*

Open the **Instance refresh** tab. The refresh waits at the checkpoint with one new server.

![Instance refresh waiting at its checkpoint](img/trk2-03-step-05-refresh-checkpoint.png)
*Captured 2026-12.*

The bad release rolls back, and the history keeps the reason.

![Instance refresh history: the first refresh failed because of the alarm and its rollback succeeded, the second one succeeded](img/trk2-03-step-05-refresh-rolled-back.png)
*Captured 2026-12.*

To start one by hand: **Instance refresh → Start instance refresh**, then *Launch before terminating*, checkpoint **25%** with a delay of **3 minutes**, **CloudWatch alarm** `halcyon-trk203-servers-5xx`, and **Auto rollback** on.

*Matching code:* `servers.tf`; the refresh itself is `rel_servers` in `scripts/lab.py`.

### Step 5. Elastic Beanstalk: traffic splitting
**Search `Elastic Beanstalk` → Environments → `halcyon-trk203-production` → Configuration → Monitoring and updates → Edit → Deployment policy.**

Choose **Traffic splitting**, **10**% and **5** minutes. There's no field for an alarm here.

![Beanstalk deployment policy: traffic splitting, 10 percent, 5 minutes](img/trk2-03-step-06-beanstalk-policy.png)
*Captured 2026-12.*

During the bad release the environment is **Degraded**, and events report the share of failing requests.

![Beanstalk environment Degraded, with warnings about failing requests](img/trk2-03-step-06-beanstalk-degraded.png)
*Captured 2026-12.*

With little traffic, Beanstalk says it can't judge one server's health. That's why quiet services need test traffic during a canary.

![Beanstalk health page: insufficient request rate to determine application health](img/trk2-03-step-06-beanstalk-low-traffic.png)
*Captured 2026-12.*

In the end: **Failed to deploy application**, and the new servers are removed. Customers are back on 1.0.0.

![Beanstalk events: deployment failed, terminating new instances](img/trk2-03-step-06-beanstalk-rolled-back.png)
*Captured 2026-12.*

The fix passes its evaluation: health **Ok**, running version **2.0.1**.

![Beanstalk environment healthy on version 2.0.1](img/trk2-03-step-06-beanstalk-good.png)
*Captured 2026-12.*

*Matching code:* `local.beanstalk_settings` in `beanstalk.tf`.

### Step 6. The prompt and the model: AppConfig
**Search `AppConfig` (it's part of Systems Manager) → Applications → `halcyon-trk203` → `prompts`.**

The flag `summary_prompt` has **2 variants**. The first has the rule `(split pct::5 by::$claimId)`. The second has no rule, so it's what everyone else gets.

![AppConfig feature flag with two variants, described as a new prompt for 5 percent of claims](img/trk2-03-step-07-appconfig-flag.png)
*Captured 2026-12.*

**Environments → `production` → Monitors** holds the alarm that can stop a prompt.

![AppConfig environment monitor: the function's error alarm and the role that reads it](img/trk2-03-step-07-appconfig-monitor.png)
*Captured 2026-12.*

After `prompt bad`, the environment shows the newest deployment **Rolled back**.

![AppConfig deployments: version 4 rolled back, earlier ones complete](img/trk2-03-step-07-appconfig-rolled-back.png)
*Captured 2026-12.*

Open the deployment number for the reason: **stopped due to CLOUDWATCH_ALARM**.

![AppConfig deployment 4 stopped because of the CloudWatch alarm](img/trk2-03-step-07-appconfig-why.png)
*Captured 2026-12.*

*Matching code:* `prompts.tf`.

# Say it back
If you can answer these without looking, you can explain this lab:

1. Release 2.0.0 passed its health check. What caught it?
2. Why does the containers alarm add up two target groups?
3. What does the circuit breaker catch that the alarm doesn't?
4. Why was the ECS canary almost too short?
5. Why is the first group on EC2 25% of customers, not 10%?
6. Which runtime can't use your alarm, and what does it use instead?
7. What may the AI teammate do, and what may it never do?
