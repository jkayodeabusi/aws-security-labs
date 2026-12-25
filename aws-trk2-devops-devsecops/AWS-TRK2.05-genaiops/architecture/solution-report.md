# AWS-TRK2.05 · GenAIOps on AWS: Versioning, Evaluating and Deploying Bedrock Agents

**Solution report** · status: built, tested and torn down 2026-12-25 (us-east-1) · results are real lab output (exhibits A–I)

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | the claims triage lead. Inner shape: reconstruction, what happened in those three days |
| **The problem** | a friendlier prompt sent suspicious claims to the fast track for three days. Nothing was broken, so nothing alarmed |
| **What must stay true** | no prompt, model or agent reaches customers without passing the same test, and we can always say which one is live |
| **Track and tags** | Track 2 · Block D (Ship It) · DevOps + AI |

---

## 1. The business scenario

An AI agent reads each new claim and picks a route: pay fast, send an adjuster, or look for fraud. The triage lead asks:

> A prompt change broke claim triage for three days and nobody noticed. Show me what changed, who let it out, and what stops it next time.

## 2. One prompt's journey

1. **The author publishes a prompt version.** It's frozen, and nobody uses it yet.
2. **A person has approved the model** in the registry, after reading its score.
3. **The gate sends 24 golden claims** through the new prompt and the approved model, and code compares the routes.
4. **If it passes, the deploy step** makes a new agent version and points `production` at it.
5. **Customers' claims** go to `production`, never to a draft.
6. **The Flow** sends a suspicious claim out by its own door.

## 3. Architecture

```mermaid
flowchart LR
  author(["Prompt author"]) --> pm["① Bedrock Prompt Management"]
  build["Build and score a model"] --> reg["② SageMaker Model Registry"]
  person(["A person"]) -- approves --> reg --> ep["Model endpoint"]
  pm --> gate["③ Release gate<br/>24 golden claims"] -- asks --> ep
  gate -- passed --> deploy["④ Deploy step"] --> rt["⑤ AgentCore Runtime<br/>production"]
  claim(["New claim"]) --> flow["⑥ Bedrock Flow"] --> rt --> ep
  rt --> tools["Memory · Code Interpreter"]
  flow -- suspicious --> hold["Hold and call"]
```

The release path and the claim path are separate. A failed release changes nothing for customers.

## 4. Services

| Service | Job here | What it stops | The one setting | Role |
|---|---|---|---|---|
| Bedrock Prompt Management | frozen, numbered prompts | "who changed the prompt?" | use a version, never the draft | taught |
| SageMaker Model Registry | score and approval for every model | an untested model in production | approval status, set by a person | taught |
| The gate (CodePipeline + CodeBuild) | scores 24 golden claims | a worse prompt | two rules: 80% right, 0 suspicious paid | taught |
| Bedrock AgentCore Runtime | runs the agent; one version per release | a change nobody can undo | our own endpoint, not DEFAULT | taught |
| AgentCore Memory | remembers what was decided | an agent that forgets a claim | how long to keep it | taught |
| AgentCore Code Interpreter, Browser | sums and web pages in a sandbox | a model that guesses a total | which tools the role may start | taught |
| Bedrock Flows | the branch after triage | a suspicious claim in the normal queue | an alias on a version | taught |
| Bedrock Evaluations (judge) | grades the reasons | nothing: it advises | which model judges | AI, throttled here |
| SageMaker endpoint | runs our own open model | waiting for quota | bills by the hour | reused |

## 5. The decision: a gate, or a dashboard?

| | Gate | Dashboard |
|---|---|---|
| When it speaks | before customers see it | after |
| What it needs | golden claims, kept up to date | traffic, and somebody who looks |
| What it costs you | 2 to 3 minutes per release, and an argument now and then | nothing, until the day it does |
| What it misses | claims nobody thought of | small moves, like prompt 3 |

**Both, but the gate decides.** The dashboard shows you which claims to add to the gate.

## 6. Design rules

- **Customers use a version, never the draft.** ([Prompt versions](https://docs.aws.amazon.com/bedrock/latest/userguide/prompt-management-deploy.html))
- **Make your own `production` endpoint.** AgentCore moves its DEFAULT endpoint to every new version by itself. ([Versions and endpoints](https://docs.aws.amazon.com/bedrock-agentcore/latest/devguide/agent-runtime-versioning.html))
- **The build can't approve its own model.** ([Approval status](https://docs.aws.amazon.com/sagemaker/latest/dg/model-registry-approve.html))
- **Test what ships.** The gate and the agent import the same file.
- **Give the expensive mistake its own rule.** An average hides it.
- **Code checks what code can check.** Use a judge model for what's left, like tone. ([Judge evaluations](https://docs.aws.amazon.com/bedrock/latest/userguide/evaluation-judge.html))
- **Don't start new work on SageMaker Clarify or Model Monitor.** AWS closed both to new customers. ([Availability change](https://docs.aws.amazon.com/sagemaker/latest/dg/clarify-availability-change.html))

## 7. The AI features

- **AI as the asset:** the prompt, the model and the agent are all versioned, tested and released.
- **AI as the teammate:** a judge model grades the agent's reasons. **Not seen working:** the account's Bedrock quota was 0, so it answered `ThrottlingException`. The gate doesn't need it.

## 8. The stress test

We replayed the bad change. **Result (E):** the friendly prompt got 9 of 24 right and would have paid 7 suspicious claims. The gate stopped it after 122 seconds, and production didn't move. Then we tried a harder one, with every rule kept and only kinder words: 88% right, above the line, but one suspicious claim would have been paid. **Stopped (F).**

## 9. Build phases and results (2026-12-25, us-east-1)

| Phase | Build | Exhibit | What happened |
|---|---|---|---|
| 1 | two models, the registry | A, B | the small one failed; hosting it was refused |
| 2 | prompts, gate, deploy | C, E, F | one release shipped, two were stopped |
| 3 | the agent, memory, tools, the Flow | D | three claims, three routes |
| 4 | drift, fairness, rollback | G, H, I | 217 s back to the version before |

The console view of the same run is in the lab's `guide/img/`.

## 10. The lab
Terraform (34 resources), an agent of about 90 lines, a gate with 24 golden claims, two tested measures, `scripts/lab.py`, and a guide with every terminal and console screen. Cost gate: `enable_sagemaker_endpoint`.

## 11. To decide
- Who owns the golden claims, and who adds one after every mistake.
- How many times to run the gate when a score is close. Ours gave 22 and 21 for the same prompt.
- What the agent may remember about a customer, and for how long.

## 12. Sources
AWS documentation linked above, read 2026-12-25. Results: this lab's own run.
