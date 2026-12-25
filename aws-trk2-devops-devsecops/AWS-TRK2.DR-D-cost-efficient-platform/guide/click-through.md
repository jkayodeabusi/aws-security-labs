# AWS-TRK2.DR-D · Click-through guide: Designing a Cost-Efficient AWS Delivery Platform for AI Apps

There are two ways through this Design Room, and both end in the same place:

- **Part A** runs it as code: Terraform builds the money controls, and `scripts/lab.py` measures.
- **Part B** finds the same objects in the AWS console and shows the setting that matters on each page.

Region: **US East (N. Virginia) us-east-1**. Billing pages have no Region. Each console step gives the click path first (search bar → service → left menu → page).

> **Screenshots:** captured 2026-12-25 from the lab's real objects, with account IDs and names blurred. Your numbers will differ.

**The story in one line:** know who spent it, hear about it early, stop paying for what nobody uses, and only then talk about discounts.

# Part A · The infrastructure-as-code run

Run Terraform in `terraform/`, and everything else from the lab folder.

### A1. Apply
```powershell
terraform init
terraform apply -var enable_account_settings=true
```

![Terminal: Terraform creates budgets, tags, two services and the alerts](img/trk2-dr-d-iac-01-apply.png)
*Captured 2026-12. The last lines are from a second apply, after we changed the model behind the profiles.*

> **What we got wrong first.** The first apply stopped at the Bedrock inference profile: its description may not contain an apostrophe. Then the profile pointed at Claude, which needs a use-case form in a new account. We switched to Amazon Nova Lite.

### A2. Read the real bill
This is our test account, not the made-up company.

![Terminal: this month's bill by service, 13.53 dollars against a budget of 5](img/trk2-dr-d-iac-02-bill.png)
*Captured 2026-12.*

Two things to notice. The list uses AWS's names, and a CFO can't do anything with "EC2 - Other". That's what the cost category is for, but it still says **not sorted yet**: a new category can take [up to 24 hours](https://docs.aws.amazon.com/awsaccountbilling/latest/aboutv2/manage-cost-categories.html).

*Matching code:* `aws_ce_cost_category.platform` in `money.tf`, and `cost/parts.json`.

### A3. The platform as built, and redesigned
Every line has a quantity (ours), a price (from AWS, read today) and a reason.

![Terminal: the cost model, 4,001 dollars as built and 717 redesigned](img/trk2-dr-d-iac-03-model.png)
*Captured 2026-12.*

**Look at the biggest line first.** $1,518 of the $4,001 is one thing: sending the same policy text to the AI 400,000 times.

### A4. Ask a second calculator
Never trust a cost model that only its author checked. `estimate` sends the same quantities to the AWS Pricing Calculator.

![Terminal: the AWS Pricing Calculator and our model give the same dollars](img/trk2-dr-d-iac-11-estimate.png)
*Captured 2026-12. Without the model tokens.*

This proves the **prices and the sums**. It doesn't prove the **quantities**. For those you need real use (A12).

### A5. What one question costs
![Terminal: 3,450 tokens for the whole policy, 406 for the chapters that matter](img/trk2-dr-d-iac-04-tokens.png)
*Captured 2026-12.*

Bedrock can count tokens without running the model, for free. So you can know the price before you ship.

### A6. The same job, two runtimes
![Terminal: the same small job on six Lambda sizes and one Fargate task](img/trk2-dr-d-iac-05-bench.png)
*Captured 2026-12.*

- On x86, **512 MB is cheaper than 128 MB**: it gets more CPU and finishes much sooner.
- Fargate is the cheapest **per job**, but only if it's busy all month. Below about 14 million jobs, Lambda wins.
- Times move a little between runs. Measure your own job, more than once.

### A7. Dev sleeps at night
`hours` doesn't wait for the evening. It sets a one-time evening for the next minute, and then a morning.

![Terminal: the dev service goes to 0 tasks and comes back](img/trk2-dr-d-iac-06-hours.png)
*Captured 2026-12.*

*Matching code:* `aws_appautoscaling_scheduled_action.hours` in `service/main.tf`.

### A8. The golden path says no
![Terminal: no owner, no budget and an own runtime are all refused](img/trk2-dr-d-iac-07-refuse.png)
*Captured 2026-12.*

The refusal comes from `terraform plan`, before anything exists. *Matching code:* the `validation` blocks in `variables.tf`.

### A9. A team calls the model
![Terminal: the call goes through the claims team's profile and is throttled](img/trk2-dr-d-iac-08-team.png)
*Captured 2026-12. Our account's daily token quota is 0, so the call is throttled. The tag is what this step is about.*

### A10. What a commitment would save
![Terminal: one-year discounts of 12 to 28 percent, and no recommendation from AWS](img/trk2-dr-d-iac-09-discount.png)
*Captured 2026-12.*

Read [ADR 5](../docs/adr/0005-commit-last.md) before you buy one. If you commit first, you promise to keep paying for the waste.

### A11. Limits
![Terminal: Fargate, Lambda, EC2 and network quotas and how much is used](img/trk2-dr-d-iac-10-quotas.png)
*Captured 2026-12.*

A quota also protects you: it's the most you can spend by accident.

### A12. What the optimizers know
![Terminal: Compute Optimizer has no findings yet, and the review goes from 10 high risks to 2](img/trk2-dr-d-iac-12-evidence.png)
*Captured 2026-12.*

Nothing yet, and that's an honest result: Compute Optimizer needs 24 to 30 hours of metrics. The second half is a Well-Architected review. It counts risks from **your own answers**, so it's a checklist, not a proof.

### A13. Stress test: ten times the questions
![Terminal: with ten times the questions the redesign costs 1,807 dollars, 120 percent of the budget](img/trk2-dr-d-iac-13-ten-times.png)
*Captured 2026-12.*

The old design would cost $20,633. The new one costs $1,807, and that's **over the budget again**. A good design doesn't make growth free. It gives you an alert, and time to decide.

### A14. Clean up
```powershell
python scripts/lab.py cleanup
terraform destroy -var enable_account_settings=true
```

![Terminal: everything is destroyed](img/trk2-dr-d-iac-14-destroy.png)
*Captured 2026-12.*

# Part B · The same thing in the console

### Step 1. The budget and its alerts
**Search bar → Billing and Cost Management → left menu: Budgets and Planning → Budgets**

![The Budgets page: the platform budget is at 270 percent](img/trk2-dr-d-step-01-budgets.png)
*Captured 2026-12.*

Look at **Current vs. budgeted** and **Forecasted amount**. Click `halcyon-trk2drd-platform`, then the **Alerts** tab.

![Budget details: the alerts at 80 percent, forecast and 100 percent show Exceeded](img/trk2-dr-d-step-01-budget-alerts.png)
*Captured 2026-12.*

**The setting that matters:** the **Forecasted** alert. The other two tell you that the money is gone. This one can warn you before.

To make one by hand: **Create budget → Customize → Cost budget → amount → Add an alert threshold → Trigger: Forecasted.**

*Matching code:* `aws_budgets_budget.platform`.

### Step 2. Days that weren't normal
**Billing and Cost Management → left menu: Cost and Usage Analysis → Cost Anomaly Detection → Detected anomalies**

![Cost Anomaly Detection: six anomalies, the largest plus 1,245 percent](img/trk2-dr-d-step-02-anomalies.png)
*Captured 2026-12.*

Nobody set a number for these. The largest is **+1,245.83%**, and it's $2.99. So also give the alert a minimum in dollars (**Alert subscriptions → Threshold**). Ours is $5.

*Matching code:* `aws_ce_anomaly_subscription.money`.

### Step 3. The page you may not see
**Billing and Cost Management → left menu: Cost Organization → Cost Categories**

![Cost Categories: IAM user access not activated](img/trk2-dr-d-step-03-billing-access.png)
*Captured 2026-12.*

We show this one on purpose, because many people get stuck here. An administrator isn't enough: the **root user** has to allow it once, under **account menu (top right) → Account → IAM user and role access to Billing information → Edit → Activate**. The same wall hides Cost Explorer and Bills. We left it closed, so those pages aren't in this guide. The scripts read the same numbers through the API.

### Step 4. What the AI costs
**Billing and Cost Management → left menu: Cost and Usage Analysis → AI Costs**

![The AI Costs page with zero dollars today](img/trk2-dr-d-step-04-ai-costs.png)
*Captured 2026-12. $0, because our Bedrock quota is 0.*

On the right, open **Group by**. Our `Team` tag comes from the inference profile. The page also offers AI cost budgets for each user, but those need IAM Identity Center.

*Matching code:* `aws_bedrock_inference_profile.team`.

### Step 5. A service with its labels and its hours
**Search bar → Elastic Container Service → left menu: Clusters → `halcyon-trk2drd` → Services → `halcyon-trk2drd-scanner` → Tags**

![The scanner service with six tags: team, environment, service and more](img/trk2-dr-d-step-05-tags.png)
*Captured 2026-12.*

The team didn't type these. The golden path did. Now the tab **Service auto scaling → Scheduled actions**:

![Scheduled actions: evening sets 0 tasks, morning sets 1, on weekdays](img/trk2-dr-d-step-05-schedule.png)
*Captured 2026-12, while the service was asleep. `test-morning` is the one-time alarm clock from step A7.*

**The setting that matters:** Min **and** Max are 0 in the evening. With only Min at 0, nothing goes to sleep.

To use the tags on the bill: **Billing and Cost Management → Cost Organization → Cost Allocation Tags → select → Activate.** (Behind the same wall as step 3.)

### Step 6. Limits
**Search bar → Service Quotas → left menu: AWS services → AWS Fargate**

![Service Quotas: 30 vCPUs for Fargate, on demand and Spot](img/trk2-dr-d-step-06-quotas.png)
*Captured 2026-12.*

Click a quota name to see its graph and to ask for more. *Matching code:* `aws_cloudwatch_metric_alarm.fargate_quota` rings at 80%.

### Step 7. The second calculator
**Billing and Cost Management → left menu: Budgets and Planning → Pricing Calculator → Saved estimates → `halcyon-trk2drd-as-built`**

![Pricing Calculator: nine lines, 2,152.56 dollars a month](img/trk2-dr-d-step-07-estimate.png)
*Captured 2026-12.*

Look at **Estimated cost** at the bottom right: **$2,152.56**, the same as our model without tokens. Open a row to see each quantity.

### Step 8. What AWS learned from real use
**Search bar → Compute Optimizer → left menu: Dashboard**

![Compute Optimizer: collecting and analyzing data](img/trk2-dr-d-step-08-optimizer.png)
*Captured 2026-12, a few minutes after we switched it on.*

Come back the next day. The pages to read first are **Rightsizing → Lambda functions** and **ECS services on Fargate**, then **Idle resources**.

*Matching code:* `aws_computeoptimizer_enrollment_status.this`, behind `enable_account_settings`.

### Step 9. The review
**Search bar → Well-Architected Tool → left menu: Workloads → `halcyon-trk2drd`**

![The workload: 11 of 57 questions answered, 2 high risks, 3 medium](img/trk2-dr-d-step-09-review.png)
*Captured 2026-12.*

Click **Continue reviewing** and read the two high risks that are left. Then **Save milestone**, so you can compare next quarter.

### Step 10. An AI that watches the bill (looked at, not switched on)
**Billing and Cost Management → left menu: Ops Agent for FinOps (Preview)**

![The start page of AWS Ops Agent for FinOps](img/trk2-dr-d-step-10-ops-agent.png)
*Captured 2026-12.*

It explains cost changes and finds savings. It starts with **Set up organization-wide access**, which lets it read **every account** in your organization. That's a decision for the people who own those accounts, so we stopped here.

# Say it back
If you can answer these without looking, you can explain this lab:

1. The bill is 2.7 times the budget. Which three questions do you ask before you change anything?
2. Which budget alert can warn you before the money is gone?
3. Why did 512 MB cost less than 128 MB?
4. When is Fargate cheaper than Lambda, and when isn't it?
5. The Pricing Calculator agrees with the model. What does that prove, and what doesn't it prove?
6. Why do we buy a Savings Plan last?
7. With ten times the questions, the new design is over the budget. Did the design fail?
