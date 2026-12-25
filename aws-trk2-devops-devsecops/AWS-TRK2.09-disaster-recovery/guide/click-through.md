# AWS-TRK2.09 · Click-through guide: Testing AWS Disaster Recovery and RTO/RPO

There are two ways through this lab, and both end in the same place:

- **Part A** runs it as code: Terraform builds the service in two Regions, and `scripts/lab.py` breaks it and measures.
- **Part B** finds the same objects in the AWS console and shows the setting that matters on each page.

Regions: **us-east-1** is the main one, and **us-west-2** is the standby. Each step says which one to pick at the top right. Each console step gives the click path first (search bar → service → left menu → page).

> **Screenshots:** captured 2026-12-25 from the lab's real objects, with account IDs and names blurred. Your numbers will differ.

**The story in one line:** the regulator signed 15 minutes and 1 minute, so we break a zone, a Region and the copy, and keep a clock running.

# Part A · The infrastructure-as-code run

Run Terraform in `terraform/`, and everything else from the lab folder.

### A1. Get ready
Put your own public address into `terraform.tfvars`.

```powershell
terraform init
```

![Terminal: terraform init finds two providers](img/trk2-09-iac-01-init.png)
*Captured 2026-12.*

### A2. Read the plan
```powershell
terraform plan -var enable_aurora_global=true
```

![Terminal: 68 resources, many of them twice, as module.primary and module.standby](img/trk2-09-iac-02-plan.png)
*Captured 2026-12. The end of the list.*

Almost everything appears twice: `module.primary` and `module.standby`. It's **one** module (`terraform/region/`). If you build the second Region by hand, it's different on the day you need it.

### A3. Apply
```powershell
terraform apply -var enable_aurora_global=true
```

![Terminal: the servers are ready in seconds, the load balancers in two minutes, the databases in six](img/trk2-09-iac-03-apply.png)
*Captured 2026-12. Put together from three applies.*

> **What we got wrong first.** Two things stopped the first apply.
> - The recovery plan has two workflows: there, and back. We wrote them in our order, AWS returned them sorted by Region, and Terraform called that an "inconsistent result". Now the code sorts them too.
> - A resource group can't hold an Auto Scaling group. So the script hands that one to Resilience Hub directly.

### A4. Is everybody home?
```powershell
python scripts/lab.py ready
```

![Terminal: 3 of 3 servers in us-east-1, 1 of 1 in us-west-2](img/trk2-09-iac-04-ready.png)
*Captured 2026-12.*

One server is awake in the standby Region, and it takes real claims in this test. That's what **warm** means.

### A5. Ask the plan before you need it
```powershell
python scripts/lab.py plan
```

![Terminal: the plan's check says actionRequired, with missing permissions](img/trk2-09-iac-05-plan-check-first.png)
*Captured 2026-12, right after the first apply.*

ARC checks the plan by itself, in **both** Regions, and found two problems. The plan's role was missing permissions. And the DNS records didn't exist yet when it looked. Without this check, we'd have found out on the worst day.

![Terminal: both Regions say passed](img/trk2-09-iac-06-plan-check.png)
*Captured 2026-12, after the fix.*

*Matching code:* `aws_iam_role_policy.plan` in `recover.tf`.

### A6. What does the design promise on paper?
```powershell
python scripts/lab.py score
```

![Terminal: Resilience Hub says 38 of 100, and the Region target is breached](img/trk2-09-iac-07-score.png)
*Captured 2026-12.*

Resilience Hub doesn't break anything. It reads the design. It says that coming back from a lost Region would take 6,000 seconds, because each load balancer lives in a single Region. We already have the second one, and it can't know that they belong together. So this is a **question**, not an answer. The answer comes from the test.

The points are honest, though: 0 of 20 for procedures, and 0 of 20 for tests.

### A7. What does being ready cost?
```powershell
python scripts/lab.py price
```

![Terminal: pilot light 136 dollars, warm standby 142, active-active 156](img/trk2-09-iac-08-price.png)
*Captured 2026-12. List prices, with one tiny server standing for a fleet.*

### A8. Game day 1: one zone
First the red button. Know that it works **before** you break something.

```powershell
python scripts/lab.py stop
```

![Terminal: the red button ends all experiments](img/trk2-09-iac-16-stop.png)
*Captured 2026-12.*

Now cut one zone off from the database.

```powershell
python scripts/lab.py gameday zone
```

![Terminal: about a third of the claims fail, the load balancer says 3 of 3 healthy, and the shift ends it](img/trk2-09-iac-09-zone.png)
*Captured 2026-12.*

Read the line in the middle: **the load balancer still says 3 of 3 healthy**. The server in that zone is up, and it says "I'm fine". It just can't save anything. Health checks ask the server. Customers ask for a result.

The **zonal shift** moves traffic away from the zone. You don't need to know the cause, and you can undo it.

*Matching code:* `local.experiments.zone` in `break.tf`.

### A9. Game day 2: the whole Region
```powershell
python scripts/lab.py gameday region
```

![Terminal: nobody answers, the plan runs from us-west-2, RTO 71 seconds and RPO 0](img/trk2-09-iac-10-region.png)
*Captured 2026-12.*

| Time | What happened |
|---|---|
| 06:57:00 | Every server is terminated, and AWS refuses to start new ones there. |
| 06:57:24 | Nobody answers. "We go." The plan starts **from us-west-2**. |
| 06:57:55 | The servers have grown. |
| 06:58:20 | The first claim is saved in us-west-2. |
| 06:59:57 | The plan is finished. Customers were back long before. |

**RTO: 71 seconds. RPO: 0 of 103 claims.** The script decided at once. A person needs longer, and the rest of the 15 minutes is for them.

*Matching code:* `aws_arcregionswitch_plan.claims` in `recover.tf`.

### A10. Go home
Wait until the experiment is over (20 minutes), and then:

```powershell
python scripts/lab.py back
```

![Terminal: customers move back to us-east-1, 0 of 925 claims failed](img/trk2-09-iac-11-back.png)
*Captured 2026-12. Some lines left out.*

Nobody noticed. For a few seconds, both Regions answered. The way home is the second workflow in the same plan.

### A11. Stress test: the copy stops
```powershell
python scripts/lab.py gameday copy
```

![Terminal: no failures, no number from the metric, and most claims missing in us-west-2](img/trk2-09-iac-12-copy.png)
*Captured 2026-12.*

No customer sees anything. No server is red. And if the Region died now, **344 of 360 claims would be gone**: more than the signed minute.

Look at what the metric said: **nothing**. `ReplicationLatency` measures copies that arrive. If none arrive, there's no number, and an alarm on "too high" stays quiet.

> **What we got wrong first.** Our script printed the last numbers it could find, and they looked healthy. They were from **before** the pause. Now it prints one line for each minute, also for the empty ones.

### A12. The models say no
```powershell
python scripts/lab.py ask
```

![Terminal: three models refuse, and the customer gets a saved sentence](img/trk2-09-iac-13-ask.png)
*Captured 2026-12. Our account's model quota is 0, so every model refuses. That's a good test.*

Another Region first, then a smaller model, then a sentence that people approved. The answer is HTTP 200, and it's useful.

*Matching code:* `ask()` in `app/server.py`.

### A13. The other database (gate: `enable_aurora_global`)
```powershell
python scripts/lab.py aurora
```

![Terminal: the writer moves to us-west-2 in 47 seconds and back in 46](img/trk2-09-iac-14-aurora.png)
*Captured 2026-12. Run it twice: there and back.*

This is a **switchover**: planned, both sides healthy, nothing lost. If the main Region is really gone, it's a **failover**, and the last writes can be lost.

### A14. The old server (gate: `enable_drs`)
```powershell
python scripts/lab.py drs agent
python scripts/lab.py drs status     # wait until it says CONTINUOUS
python scripts/lab.py drs drill
```

![Terminal: the copy is continuous, and the drill starts the server in us-west-2](img/trk2-09-iac-15-drill.png)
*Captured 2026-12.*

Nobody has the installer for this server. So Elastic Disaster Recovery copies its **disk**, all the time. A **drill** starts the copy in the other Region, and the original doesn't notice.

> **What we got wrong first.** The agent's installer stopped with "No space left on device", on a disk that was almost empty. On Amazon Linux 2023, `/tmp` is in memory. We install from `/var/tmp`.

### A15. Clean up the same day
```powershell
python scripts/lab.py cleanup
terraform destroy -var enable_aurora_global=true -var enable_drs=true
```

![Terminal: the leftovers of the runs are removed, then all resources](img/trk2-09-iac-17-destroy.png)
*Captured 2026-12. Our clean-up took four runs of `cleanup` and four of `destroy`, joined here; see below why.*

`cleanup` first: the drill's server, the replication server, its disks, its snapshots, its job records and a security group the service makes aren't in Terraform.

> **What we got wrong first.** Three things. Our `cleanup` stopped halfway: AWS doesn't let go of the old server while its drill server still exists, and ours needed longer than the 90 seconds we gave it. Then `destroy` failed with "Cannot delete Replication Configuration Template": AWS keeps it until the **records** of old drills are deleted too, and until then the old server keeps running, and billing. Last, the VPC in us-west-2 wouldn't go: the service had put its own security group in it. Now the script waits, and deletes the records and the group. Read the last line of `destroy`: it must say **Destroy complete!** After a cleanup, always look at **EC2 → Instances** and **Snapshots** in us-west-2 yourself.

One thing stays: the role `AWSServiceRoleForElasticDisasterRecovery`. It costs nothing. If you don't use the service, delete it under **IAM → Roles**, but only **after** `destroy` is complete: the service needs it to clean up.

# Part B · The same things in the console

### Step 1. One name, two answers
**Search bar → Route 53 → left menu: Hosted zones → `halcyon.test`**

![Two records for claims.halcyon.test, one primary and one secondary](img/trk2-09-step-01-dns-records.png)
*Captured 2026-12.*

Two records with the same name: **Primary** and **Secondary**. Each has a health check, and here's the trick: those checks belong to the recovery plan. They don't measure anything. The plan switches them, like a lamp.

*Matching code:* `aws_route53_record.claims`.

### Step 2. The data is already there
**DynamoDB (us-east-1) → left menu: Tables → `halcyon-trk209` → tab: Global tables**

![The global table with its replica in us-west-2](img/trk2-09-step-02-global-table.png)
*Captured 2026-12.*

One replica, in Oregon. Every claim is copied there, usually within about a second.

*Matching code:* `aws_dynamodb_table.claims`.

### Step 3. The recovery plan, as an object
**Search bar → Application Recovery Controller → left menu: Multi-Region → Region switch → `halcyon-trk209`**

![The Region switch plan with its two workflows](img/trk2-09-step-03-recovery-plan.png)
*Captured 2026-12.*

Two steps: grow the servers, then move the customers. In that order. Now open the plan's **evaluation**.

![The plan evaluation with its warnings](img/trk2-09-step-03-plan-evaluation.png)
*Captured 2026-12, before the check ran again.*

These warnings are the most useful thing on the page. Read them every month, not only on game days.

### Step 4. What Resilience Hub thinks
**Search bar → Resilience Hub → left menu: Applications → `halcyon-trk209`**

![The resiliency score, 38 of 100](img/trk2-09-step-04-resilience-score.png)
*Captured 2026-12, before any test.*

Don't collect points. Open the parts with 0 and ask if they matter to you. For us they did: we had no written procedures.

*Matching code:* `aws_resiliencehub_resiliency_policy.signed`.

### Step 5. An experiment and its red button
**Search bar → AWS FIS → left menu: Resilience testing → Experiment templates**

![The template that cuts one zone off from the database](img/trk2-09-step-05-fis-template.png)
*Captured 2026-12.*

Look for the **stop condition**. It's an alarm. If it goes on, the experiment ends. Never start one without it.

![The zone experiment while it's running](img/trk2-09-step-05-fis-running.png)
*Captured 2026-12.*

*Matching code:* `aws_fis_experiment_template.this`.

### Step 6. Leave one zone
**Application Recovery Controller → left menu: Multi-AZ → Zonal shift**

![The zonal shift for the main load balancer](img/trk2-09-step-06-zonal-shift.png)
*Captured 2026-12.*

To do it by hand: **Start zonal shift**, pick the zone, the load balancer and an **expiry**. It ends by itself, so nobody forgets it. Below it, **zonal autoshift** lets AWS do the same when it sees a zone in trouble.

*Matching code:* `aws_arczonalshift_zonal_autoshift_configuration.main`.

### Step 7. Leave the Region
First, what we broke: **AWS FIS → Experiment templates**.

![The Region template: terminate the servers, and refuse new ones for 20 minutes](img/trk2-09-step-07-fis-region.png)
*Captured 2026-12.*

Two actions together. If you only terminate the servers, Auto Scaling starts new ones, and you've tested nothing.

Now change to **US West (Oregon) us-west-2** at the top right. **Application Recovery Controller → Region switch → `halcyon-trk209` → Executions**

![The plan is running](img/trk2-09-step-07-plan-running.png)
*Captured 2026-12.*

![The plan is finished: grow the servers, then move the customers](img/trk2-09-step-07-plan-completed.png)
*Captured 2026-12.*

We're in Oregon on purpose. If you practise from the main Region, you practise something that won't be there.

### Step 8. The other database (gate)
**Aurora and RDS (us-west-2) → left menu: Databases → `halcyon-trk209`**

![The global database with a writer and a reader Region](img/trk2-09-step-08-aurora-global.png)
*Captured 2026-12.*

See which cluster is the **Primary**. **Actions → Switch over or fail over global database** offers both words from A13. Read them before you click.

*Matching code:* `aws_rds_global_cluster.this`.

### Step 9. The old server (gate)
**US West (Oregon) → search bar → Elastic Disaster Recovery → left menu: Source servers → the server**

![The first copy of the disk, 99 percent](img/trk2-09-step-09-first-copy.png)
*Captured 2026-12. The first copy took about 12 minutes for 8 GiB.*

![The server is Ready, and a drill has started](img/trk2-09-step-09-ready.png)
*Captured 2026-12.*

**Ready** is the word you're waiting for. Then **Initiate recovery job → Initiate drill**. It took **7.6 minutes**, and most of that is turning the disk into one that starts on EC2. The result is under **Recovery job history**:

![The drill's log, from the snapshot to the started server](img/trk2-09-step-09-drill.png)
*Captured 2026-12.*

*Matching code:* `drs.tf`, and `drs()` in `scripts/lab.py`.

### Step 10. The hole in the graph
**CloudWatch (us-east-1) → left menu: Metrics → Classic metrics → DynamoDB → `ReplicationLatency` for `halcyon-trk209`**

![The graph has a gap, and then one point at 2.6 minutes](img/trk2-09-step-10-silent-metric.png)
*Captured 2026-12, after our first copy test.*

The copy stopped just before 12:25. The graph shows **no point** there. The single dot at 2.6 minutes came when the copy ran again, and then it's too late. If you build an alarm on this metric, set **Missing data treatment** to **bad**.

# Say it back
If you can answer these without looking, you can explain this lab:

1. RTO and RPO: which one is about waiting, and which one is about lost work?
2. Three of three servers are healthy, and a third of the claims fail. How can that be?
3. Why does the recovery plan run from the standby Region?
4. Why do we need two actions to test a lost Region?
5. We measured 71 seconds. Why shouldn't you promise 71 seconds to the regulator?
6. The copy stopped. Which screen told us? Which one would you build?
7. Pilot light, warm standby or active-active: what would make you change our choice?
