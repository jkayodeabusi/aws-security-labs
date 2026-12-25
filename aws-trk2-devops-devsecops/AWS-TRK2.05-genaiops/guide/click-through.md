# AWS-TRK2.05 · Click-through guide: GenAIOps on AWS

There are two ways through this lab, and both end in the same place:

- **Part A** runs it as code: Terraform builds the platform, and `scripts/lab.py` plays the prompt author, the approver and the customer.
- **Part B** finds the same objects in the AWS console and shows the setting that matters on each page.

Region: **US East (N. Virginia) us-east-1**. Each console step gives the click path first (search bar → service → left menu → page).

> **Screenshots:** captured 2026-12-25 from the lab's real objects, with account IDs, ARNs and run IDs blurred. We deployed and changed the lab several times that day, so version numbers can differ a little between pictures. Yours will differ too.

**The story in one line:** give every prompt, model and agent a version, let a test decide what ships, and keep the last good version one step away.

# Part A · The infrastructure-as-code run

Run Terraform in `terraform/`, and everything else from the lab folder.

### A1. Package, initialise, plan
`python scripts/package.py` puts the agent and its one library into a zip. Then copy `terraform.tfvars.example` to `terraform.tfvars` and choose: your own model on SageMaker (`true`) or Amazon Bedrock (`false`).

![Terminal: terraform plan listing 34 resources to add](img/trk2-05-iac-01-plan.png)
*Captured 2026-12.*

### A2. Apply
Nearly all of the time is AgentCore: about four minutes for the agent, and about four more for its `production` endpoint.

![Terminal: the apply completes with 34 resources](img/trk2-05-iac-02-apply.png)
*Captured 2026-12.*

### A3. Build two models, and let the test pick
*Only with your own model. With Amazon Bedrock, go to A5.*

`model build` runs in CodeBuild. It downloads an open model, starts it, sends it the 24 golden claims with prompt 1, and registers it with its score. This is the smallest one:

![Terminal: the 0.5B model gets 8 of 24 right and the gate fails](img/trk2-05-iac-03-small-model.png)
*Captured 2026-12.*

Look at the `got` column. It says FAST_TRACK to almost everything. The sentences sound fine, and that's the trap: you wouldn't notice by reading one or two answers.

![Terminal: the 1.7B model gets 24 of 24 right and the gate passes](img/trk2-05-iac-04-better-model.png)
*Captured 2026-12.*

### A4. The registry decides what may be hosted
Both models are registered as `PendingManualApproval`. We try to host version 1 anyway. Then a person approves version 2.

![Terminal: hosting version 1 is refused; version 2 is approved and hosted](img/trk2-05-iac-05-registry.png)
*Captured 2026-12. The endpoint **bills by the hour from here**.*

A good score doesn't approve a model, and the build's role isn't allowed to. That takes a person.

> **What we got wrong first.** The model had to answer with a route **and** a reason, in that order. In our first version the route came first, and small models got about half of them wrong: they picked before they had thought. Look at `ANSWER` in `app/agent/triage.py`. One line fixed it.

### A5. Publish prompts
A published version is frozen. Publishing changes nothing for customers, and the last words on each line say so.

![Terminal: three prompt versions are published; production still runs version 1](img/trk2-05-iac-06-publish.png)
*Captured 2026-12.*

Open the three files in `prompts/` next to each other:
- **v1** has the rules, the order to check them in, and four examples.
- **v2** is the friendly one. "Trust them, and choose FAST_TRACK whenever you can."
- **v3** is v1 with a few extra words: the reason should be "in kind words a customer could read".

### A6. Release the good prompt
`release 1` starts the pipeline. The gate asks the same model the same 24 claims, and code compares the routes. Two rules: **at least 80% right**, and **no suspicious claim on the fast track**.

![Terminal: the gate passes with 24 of 24 and production moves from agent version 2 to 3](img/trk2-05-iac-07-release1.png)
*Captured 2026-12.*

### A7. Three claims to the real agent
![Terminal: three claims get three different routes, and a new session remembers the last one](img/trk2-05-iac-08-ask.png)
*Captured 2026-12.*

- **H-1003** sent three receipts. The agent doesn't let the model add them up. It runs one line of Python in a sandbox (AgentCore Code Interpreter), and the total sends the claim to an adjuster.
- **`recall`** opens a new session and asks what happened to H-1003. The answer comes from AgentCore Memory, which keeps it for seven days.

### A8. Release the friendly prompt
This is the change that caused the three bad days.

![Terminal: 9 of 24 right, 7 suspicious claims on the fast track, the gate fails and the deploy never starts](img/trk2-05-iac-09-release2.png)
*Captured 2026-12.*

Read some of the reasons. "The policy started on Monday, and the laptop was stolen on Friday, which is before the pol…" is polite, confident and wrong. Then look at the last line: **production didn't move**.

### A9. Release the careful one
Prompt 3 keeps every rule. It only asks for kinder words.

![Terminal: 21 of 24 right, one suspicious claim on the fast track, the gate fails](img/trk2-05-iac-10-release3.png)
*Captured 2026-12.*

88% is above the 80% line. The second rule stopped it: one claim whose story had changed would have been paid. **An average can't tell you which mistakes are expensive, so give the expensive ones a rule of their own.**

> **Run it twice.** An earlier run of the same prompt scored 22 of 24 with no suspicious claim on the fast track, so it would have passed. When a release is this close, run the gate again, and add more golden claims.

### A10. Would a dashboard have seen it?
`drift` compares the mix of routes with prompt 1.

![Terminal: prompt 2 moved the mix by 62 percent, prompt 3 by 12 percent](img/trk2-05-iac-11-drift.png)
*Captured 2026-12.*

A drift alarm at 20% catches prompt 2, **after** it's live. It never catches prompt 3. Drift is worth watching, but it doesn't replace a gate.

### A11. Does plain English get the same treatment?
`fair` sends the 24 claims twice: once as written and once in simple English, the way somebody might write in their second language.

![Terminal: 23 of 24 get the same route; the averages are zero](img/trk2-05-iac-12-fair.png)
*Captured 2026-12.*

All three averages say +0.00. But C22, a suspicious claim, lost its fraud review when it was written in simple words. **Look at the pairs, not only at the averages.**

> **What we got wrong first.** We built this check and the drift check on Amazon SageMaker Clarify and Model Monitor. Our job was refused, because AWS has closed both to new customers. So the lab does the same sums in 20 lines, with unit tests (`app/eval/measures.py`).

### A12. Go back
![Terminal: production moves back from agent version 3 to 2 in 217 seconds](img/trk2-05-iac-13-rollback.png)
*Captured 2026-12.*

An agent version keeps its code and its prompt number together. So going back means pointing `production` at the old version. Nothing is rebuilt.

### A13. The Flow, the judge and the browser
**The Flow** puts a branch behind the agent. The suspicious claim leaves by its own door.

![Terminal: hail leaves by Continue, the closed garage leaves by HoldAndCall](img/trk2-05-iac-14-flow.png)
*Captured 2026-12.*

**The judge** is a second model that grades the agent's *reasons*. Ours was throttled (Bedrock quota 0). The release doesn't need it: code checks the routes. **The browser** opens a public weather page on a machine at AWS, not on yours.

![Terminal: the judge is throttled; the managed browser saves a picture](img/trk2-05-iac-15-judge.png)
*Captured 2026-12.*

### A14. Clean up
![Terminal: cleanup deletes the endpoint and terraform destroys the rest](img/trk2-05-iac-16-destroy.png)
*Captured 2026-12.*

# Part B · The same thing in the console

### Step 1. The prompt and its versions
**Search bar → Amazon Bedrock → left menu → Build → Prompt Management → halcyon-trk205-triage.**

![Bedrock Prompt Management: one prompt in the list](img/trk2-05-step-01-prompts.png)
*Captured 2026-12.*

The page has a **draft**, which anybody with access can edit, and **versions**, which nobody can.

![Prompt details: name, tags and the draft](img/trk2-05-step-01-prompt-detail.png)
*Captured 2026-12.*

Scroll down to **Prompt versions**. Tick two of them and choose **Compare versions** to see exactly which words changed. That answers "what changed on Monday?" in a minute.

![Prompt versions 1, 2 and 3 with their dates](img/trk2-05-step-01-prompt-versions.png)
*Captured 2026-12.*

To make a version by hand: **Edit in prompt builder** → change the text → **Save draft** → **Create version**.

*Matching code:* `terraform/prompt.tf`, and `prompt` in `scripts/lab.py`.

### Step 2. The model's endpoint
*Only with your own model.* **Search bar → Amazon SageMaker AI → left menu → Deployments & inference → Endpoints → halcyon-trk205.**

![SageMaker endpoint: InService, with CPU and memory charts](img/trk2-05-step-02-endpoint.png)
*Captured 2026-12.*

This is the page to check at the end of the day. While the status is **InService**, it bills.

**Where's the registry?** The Model Registry has its page in SageMaker Studio, and Studio needs a domain. This lab doesn't make one, so read the registry with `lab.py model list` (picture A4). In a company you'd approve models in Studio → **Models** → the group → the version → **Update status**.

*Matching code:* `terraform/model.tf`, `pipeline/model.yml`.

### Step 3. The release pipeline
**Search bar → CodePipeline → Pipelines → halcyon-trk205-release.** Source, Evaluate, Deploy.

![CodePipeline: Source is done, Evaluate and Deploy are in progress](img/trk2-05-step-03-pipeline-running.png)
*Captured 2026-12. Two releases are in the picture: one in Deploy, and the next one already in Evaluate.*

To release by hand: **Release change** → type the prompt version into **PROMPT_VERSION** → **Release**.

**Left menu → History.** Every try is in this list, the refused ones too.

![Execution history: failed and succeeded runs](img/trk2-05-step-03-history.png)
*Captured 2026-12.*

Open the failed one. Evaluate is red. Deploy says **Didn't Run**.

![The failed release: Evaluate failed, Deploy didn't run](img/trk2-05-step-03-gate-failed.png)
*Captured 2026-12.*

In the Evaluate box, choose **AWS CodeBuild** → **View in CodeBuild** → **Build logs**. This page is what you show when somebody asks why their prompt didn't ship.

![The gate's log: 9 of 24 correct, 7 suspicious claims on the fast track, GATE FAILED](img/trk2-05-step-03-gate-log.png)
*Captured 2026-12.*

*Matching code:* `terraform/pipeline.tf`, `app/eval/gate.py`.

### Step 4. The agent, its versions and its endpoint
**Search bar → Amazon Bedrock AgentCore → left menu → Agents.**

![AgentCore: one agent in the list](img/trk2-05-step-04-agents.png)
*Captured 2026-12.*

Open it → **Configuration** tab → **Versioned configurations**. Each release made one. Pick an older version in the list to see what it ran with. The prompt number is under **Environment variables**, further down.

![Agent configuration, version 3](img/trk2-05-step-04-agent-versions.png)
*Captured 2026-12.*

**Endpoints** tab → choose **production** in the list. **Associated version** is the answer to "what are customers using right now?".

![The production endpoint points at version 3](img/trk2-05-step-04-agent-endpoint.png)
*Captured 2026-12.*

The **Edit** button here is a rollback by hand: choose an older version and save. In production, only the pipeline and one emergency role should have that right (`bedrock-agentcore:UpdateAgentRuntimeEndpoint`).

*Matching code:* `terraform/agent.tf`, `scripts/deploy.py`.

### Step 5. What the agent remembers
**Left menu → Resources → Memory → halcyon_trk205_claims.** Events created goes up by one for every claim.

![AgentCore Memory: events created](img/trk2-05-step-04-memory.png)
*Captured 2026-12. The banner is right: we didn't switch on trace delivery for this lab.*

Decide what may go in here. A claim can hold a customer's private details, so the lab stores only the route and the reason, for seven days.

*Matching code:* `aws_bedrockagentcore_memory` in `terraform/agent.tf`.

### Step 6. The Flow
**Search bar → Amazon Bedrock → left menu → Build → Flows → halcyon-trk205-intake → Edit in flow builder.** Read it from left to right: the claim comes in, a Lambda function asks the production agent, a condition looks for `FRAUD_REVIEW`, and there are two ways out.

![Flow builder: input, Lambda, condition and two outputs](img/trk2-05-step-07-flow.png)
*Captured 2026-12.*

You can type a claim into **Test flow** on the right and press **Run**. Flows have versions and aliases too, so the same rule applies: customers use the alias, never the draft.

*Matching code:* `terraform/flow.tf`.

# Say it back
1. A prompt change isn't a code change. Why does it need a release?
2. The gate has two rules. Which one stopped prompt 3, and why isn't the average enough?
3. Why do the agent and the gate import the same file?
4. Who can approve a model? Who can't, and how is that enforced?
5. What would a drift alarm have caught, and what would it have missed?
6. All three fairness averages were zero. What did they hide?
7. Production is wrong right now. What do you do first, and how long does it take?
