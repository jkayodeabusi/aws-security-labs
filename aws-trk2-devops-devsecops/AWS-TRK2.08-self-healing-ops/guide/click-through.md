# AWS-TRK2.08 · Click-through guide: Self-Healing AWS Operations with Systems Manager and EventBridge

There are two ways through this lab, and both end in the same place:

- **Part A** runs it as code: Terraform builds the night shift, and `scripts/lab.py` causes the trouble.
- **Part B** finds the same objects in the AWS console and shows the setting that matters on each page.

Region: **US East (N. Virginia) us-east-1**. Each console step gives the click path first (search bar → service → left menu → page).

> **Screenshots:** captured 2026-12-25 from the lab's real objects, with account IDs, ARNs and run IDs blurred. Your IDs and times will differ.

**The story in one line:** known problem, safe fix: a runbook does it alone. Known problem, risky fix: a runbook asks first. Unknown problem: an agent investigates, and a person decides.

# Part A · The infrastructure-as-code run

Run Terraform in `terraform/`, and everything else from the lab folder.

### A1. Initialise, validate, plan
Copy `terraform.tfvars.example` to `terraform.tfvars`. Set `enable_ops_agent = true` only if you want step A6.

![Terminal: terraform init and validate succeed](img/trk2-08-iac-01-init.png)
*Captured 2026-12.*

![Terminal: terraform plan listing the resources to add](img/trk2-08-iac-02-plan.png)
*Captured 2026-12. The two Ops Agent web roles came later, so a new run plans a few more.*

### A2. Apply
About three minutes. The picture shows the end of our run, which finished in two goes (see the first note below).

![Terminal: the last resources are created and the apply completes](img/trk2-08-iac-03-apply.png)
*Captured 2026-12.*

> **What we got wrong first.** License Manager answered "Service role not found" although the role had just been made. New roles need a few seconds before every service can see them. The code now waits 30 seconds (`time_sleep.license_role`).

### A3. Open the door: the fast way
`door` opens port 22 of the production group to the whole internet, and times how long it stays open. No server uses that group, so nothing is at risk.

The API call itself is the trigger: CloudTrail records it, EventBridge matches it, and the runbook closes it. **Seven seconds.** Port 443 is on the allowed list, so it stays open.

![Terminal: port 22 is open for 7 seconds, port 443 stays open](img/trk2-08-iac-04-door.png)
*Captured 2026-12.*

Now switch the fast way off and do it again. AWS Config doesn't watch calls. It looks at the **state** and finds the same problem, whoever or whatever caused it. **2 minutes 51 seconds.**

![Terminal: with only AWS Config watching, the port is open for 2 minutes 51 seconds](img/trk2-08-iac-05-door-config.png)
*Captured 2026-12.*

Why keep both? The rule is fast, but it only knows one call. Config is slower, and catches every way of getting there.

Fixing isn't enough. Somebody has to talk to the person who did it. The runbook writes that down:

![Terminal: both closed doors with who opened them and the run ID](img/trk2-08-iac-06-who.png)
*Captured 2026-12.*

### A4. A night of alerts
`storm` sends 300 alerts in a second. Half of them are noise. The other 150 have only two causes.

![Terminal: 300 alerts become 2 OpsItems](img/trk2-08-iac-07-storm.png)
*Captured 2026-12.*

Two steps do this. The **pipe's filter** drops everything that isn't high or critical, before any code runs. Then each cause gets a **deduplication string**, so a cause that's already open can't open a second item.

### A5. One wrong letter
`break` saves the database address with a letter missing. The claims lookup reads it within ten seconds, and fails.

![Terminal: the wrong address is saved, the lookup fails, the alarm goes off after 88 seconds](img/trk2-08-iac-08-break.png)
*Captured 2026-12.*

### A6. Let the agent look (optional, billed)
Nobody wrote a runbook for "a letter is missing". `agent` connects AWS Ops Agent to this account with a **read-only** role and asks why the lookup fails.

![Terminal: the agent names the overwritten setting, the user and the time](img/trk2-08-iac-09-agent.png)
*Captured 2026-12. Output shortened.*

It took 387 seconds. It found the exact overwrite, who did it and when. It also found something we hadn't asked about: **our alarm topic has no subscribers, so nobody would have been told.** That's true. This lab leaves the subscription to you.

The agent proposes. It can't change anything, because its role can't.

### A7. The runbook that asks first
`restore` starts a runbook that puts the old value back. Its first step is an **approval**, so it stops there.

![Terminal: the runbook is waiting and nothing has changed](img/trk2-08-iac-10-restore.png)
*Captured 2026-12.*

`approve` answers as the person on call. The runbook reads the old version, puts it back, and then **checks** that the lookup answers. A repair that isn't checked is a guess.

![Terminal: four steps succeed and the lookup answers again](img/trk2-08-iac-11-approve.png)
*Captured 2026-12.*

### A8. The servers
No inbound rule, no SSH key. The agent on each server calls out to Systems Manager.

![Terminal: two servers online, no inbound rules, 25 security fixes missing on each](img/trk2-08-iac-12-servers.png)
*Captured 2026-12.*

`patch scan` only looks. `patch install` installs, **one server at a time**, so one stays up.

![Terminal: the scan finds 25 missing fixes, the install brings them to 0](img/trk2-08-iac-13-patch.png)
*Captured 2026-12.*

> **Easy to get wrong.** Amazon Linux 2023 is locked to its own release, and only sees that release's updates. An old server can then report that nothing is missing. One line in `user_data` changes it to `latest`.

### A9. The licence, and news from AWS
The contract covers two database servers. The launch template carries the licence, so AWS refuses the third.

![Terminal: the third server is refused, licence limit exceeded](img/trk2-08-iac-14-third.png)
*Captured 2026-12.*

`health` tests the AWS Health rule with sample events. We hear about the services we use, and not about the others.

![Terminal: EC2 events reach us, a SageMaker event is ignored](img/trk2-08-iac-15-health.png)
*Captured 2026-12.*

### A10. Clean up
`cleanup` first, then `destroy`.

![Terminal: cleanup, then 70 resources destroyed](img/trk2-08-iac-16-destroy.png)
*Captured 2026-12.*

# Part B · The same thing in the console

### Step 1. The production group
**Search `EC2` → left menu Network & Security → Security Groups → `halcyon-trk208-production` → Inbound rules.** One rule: HTTPS from anywhere. To cause the trouble by hand: **Edit inbound rules → Add rule → SSH, Anywhere-IPv4 → Save rules**. Then refresh the page, and it's gone.

*Matching code:* `aws_security_group.production` in `main.tf`.

### Step 2. The fast trigger: Amazon EventBridge
**Search `EventBridge` → left menu Event buses → `default` → Rules tab → `halcyon-trk208-door-opened`.**

Read the event pattern as a sentence: when somebody calls `AuthorizeSecurityGroupIngress` on **this** group, and it worked. The **Targets** tab names the runbook.

![EventBridge rule with its event pattern for one API call on one security group](img/trk2-08-step-02-eventbridge-rule.png)
*Captured 2026-12.*

To make one: **Create rule → AWS services → EC2 → AWS API Call via CloudTrail → the operation → target: Systems Manager Automation**.

*Matching code:* `aws_cloudwatch_event_rule.door` and its target in `heal.tf`.

### Step 3. The second pair of eyes: AWS Config
**Search `Config` → left menu Rules → `halcyon-trk208-no-ssh-from-anywhere`, then scroll to Remediation action.**

It starts the same runbook. `GroupId` is `RESOURCE_ID`, which means "the thing that broke the rule".

![AWS Config rule with the close-door runbook as its remediation action](img/trk2-08-step-03-config-remediation.png)
*Captured 2026-12.*

To add one: **Actions → Manage remediation → Automatic remediation → choose the runbook → Resource ID parameter: GroupId**.

> **What we got wrong first.** Automatic remediation needs a role, and Config looks for it in a parameter called exactly `AutomationAssumeRole`. Any other name fails.

*Matching code:* `aws_config_config_rule.ssh` and `aws_config_remediation_configuration.ssh` in `heal.tf`.

### Step 4. The filter: EventBridge Pipes
**Search `EventBridge` → left menu Pipes → Pipes → `halcyon-trk208-alerts`.** Queue, filter, function. The **Filtering** tab holds the rule: severity high or critical. A message that doesn't match is dropped, and the function isn't started for it.

![EventBridge pipe from an SQS queue through a filter to a Lambda function](img/trk2-08-step-04-pipe.png)
*Captured 2026-12.*

*Matching code:* `aws_pipes_pipe.alerts` in `heal.tf`, and `app/open_item.py`.

### Step 5. What a person sees: OpsCenter
**Search `Systems Manager` → left menu Operations Tools → OpsCenter.** Three items after 300 alerts and one open door: two causes from the storm, and the door.

![OpsCenter summary with three open items, by source and severity](img/trk2-08-step-05-opscenter.png)
*Captured 2026-12.*

**OpsItems** tab → the item called "Closed an open door". It says which port, who opened it, and which run closed it.

![OpsItem for the closed door, with the user who opened it](img/trk2-08-step-05-who-opened.png)
*Captured 2026-12.*

The alarm also goes to one inbox. **Click the bell at the top → View all notifications**, or search `User Notifications`. Two alarm changes within five minutes are grouped into one line.

![AWS User Notifications showing the alarm changes of the lab](img/trk2-08-step-05-notifications.png)
*Captured 2026-12.*

*Matching code:* `tell.tf`.

### Step 6. The runbooks
**Systems Manager → left menu Change Management Tools → Automation.** Every run is listed, with who or what started it. One of ours is waiting.

![Automation executions: one waiting, two successful](img/trk2-08-step-06-executions.png)
*Captured 2026-12. The run called AWSMDCSetup belongs to another tool in this account.*

*Matching code:* `runbooks/close-door.yaml` and `runbooks/restore-setting.yaml`.

### Step 7. The approval
Open the waiting run. Step 1, `aPersonDecides`, is **Waiting**, and the three steps behind it haven't started. To answer: **Actions → Approve/Deny**. Without an answer it gives up after an hour.

![Runbook waiting at its approval step](img/trk2-08-step-07-approval.png)
*Captured 2026-12.*

After the approval, read the times: the last three steps took 41 seconds, and most of that is the check at the end.

![The same runbook with all four steps successful](img/trk2-08-step-07-approved.png)
*Captured 2026-12.*

Where did the old value come from? **Systems Manager → left menu Application Tools → Parameter Store → `/halcyon-trk208/db-host` → History.** Parameter Store keeps old versions, with who saved them and when.

![Parameter Store history with two versions and who saved them](img/trk2-08-step-07-parameter-history.png)
*Captured 2026-12, before the repair. Version 2 is the wrong one.*

### Step 8. The fleet
**Systems Manager → left menu Node Tools → Fleet Manager.** Both servers are Online. To get a prompt: select one → **Node actions → Connect → Start terminal session**. No port, no key, and every session belongs to an IAM user.

![Fleet Manager with two managed nodes online](img/trk2-08-step-08-fleet.png)
*Captured 2026-12.*

### Step 9. Patches
**Systems Manager → left menu Node Tools → Patch Manager → Dashboard.** Before the install: 0% compliant, two servers with missing patches.

![Patch Manager before: 0 percent compliant](img/trk2-08-step-09-patch-before.png)
*Captured 2026-12.*

After it: 100%.

![Patch Manager after: 100 percent compliant](img/trk2-08-step-09-patch-after.png)
*Captured 2026-12.*

The **Patch baselines** tab holds the rule: critical and important security fixes, seven days after their release. Seven days lets other people find the bad patches first. **Patch now** does an install by hand.

*Matching code:* `aws_ssm_patch_baseline.servers` in `heal.tf`.

### Step 10. The licence
**Search `License Manager` → left menu Self-managed licenses.** Two of two used, with a hard limit, so the next server can't start.

![License Manager with 2 of 2 licenses consumed](img/trk2-08-step-10-license.png)
*Captured 2026-12.*

*Matching code:* `aws_licensemanager_license_configuration.db` in `main.tf`.

### Step 11. AWS Ops Agent (optional)
**Search `Ops Agent` → left menu Agent spaces.** An agent space decides which accounts the agent may read. **Launch via IAM** opens its web app in a new tab.

![AWS Ops Agent spaces with the button that opens the web app](img/trk2-08-step-11-agent-space.png)
*Captured 2026-12. The other space belongs to lab TRK2.07.*

In the web app: **Incidents → The claims lookup fails.** The summary has the incident, the root cause and a mitigation that is proposed and **not started**.

![The agent's finding: a manual overwrite of the setting, with a proposed repair](img/trk2-08-step-12-agent-finding.png)
*Captured 2026-12.*

> **What we got wrong first.** The console said "Failed to launch Operator access". The web app needs a role of its own (`AIDevOpsOperatorAppAccessPolicy`), and it has to be switched on for the space. `lab.py agent` does that now.

*Matching code:* `tell.tf`.

### Step 12. Slack (optional, not run here)
**Search `Amazon Q Developer in chat applications` (formerly AWS Chatbot) → Configure new client → Slack → Allow.** Put the workspace and channel IDs in `terraform.tfvars` and apply. The alarm topic is then posted to your channel, and people there can read and not change. We had no Slack workspace, so there's no picture and no result for this step.

*Matching code:* `aws_chatbot_slack_channel_configuration.ops` in `tell.tf`.

# Say it back
If you can answer these without looking, you can explain this lab:

1. One trigger took 7 seconds and the other almost 3 minutes. Why keep the slow one?
2. Why does port 443 stay open when the runbook closes port 22?
3. 300 alerts became 2 items. Which step removed the noise, and which removed the repeats?
4. Why does one runbook ask a person, and the other doesn't?
5. What did the agent do, and what is it not allowed to do?
6. How do you get a prompt on a server with no open port and no key?
7. An old server says that no patches are missing. What do you check?
