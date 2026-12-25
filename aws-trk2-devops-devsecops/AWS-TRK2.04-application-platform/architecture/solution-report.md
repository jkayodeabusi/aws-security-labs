# AWS-TRK2.04 · EKS vs ECS vs Lambda: Building a Secure AWS Application Platform

**Solution report** · status: built, tested and torn down 2026-12-25 (us-east-1) · results are real lab output (exhibits A–H)

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | five team leads. Inner shape: the shift, one day on the platform |
| **The problem** | five teams run five different ways, and nobody can say what is safe |
| **What must stay true** | every team gets a runtime that fits, and every workload can touch only its own data |
| **Track and tags** | Track 2 · Block D (Ship It) · DevOps + Security |

---

## 1. The business scenario

The claims API is always busy. The rates service only answers other services. Receipts arrive now and then. The data science team hosts its own model and already knows Kubernetes. The partner portal is one page, run by two people.

The five leads ask for one thing:

> One place to run containers, functions and inference safely. And don't force us all onto the same tool.

## 2. A day on the platform

1. **Every image comes from one registry.** Ours are built by CodeBuild. Public ones are cached.
2. **A customer asks for an estimate.** The claims API on ECS asks `rates` by name.
3. **A receipt arrives.** A Lambda function adds it up and stops.
4. **The data science team starts its model** on EKS.
5. **Pod Identity** gives the model server one folder in S3. Other pods get nothing.
6. **The portal team runs one command** and has an HTTPS address.

## 3. Architecture

```mermaid
flowchart LR
  pub["ECR public gallery"] -. first pull .-> ecr["① Amazon ECR"]
  cb["CodeBuild"] --> ecr
  user["Customers"] --> alb["Load balancer"] --> claims["② claims API<br/>ECS on Fargate"]
  claims -- "http://rates:8000" --> rates["② rates<br/>no role"]
  claims -. one model .-> br["Amazon Bedrock"]
  s3in["S3: receipts/in"] --> fn["③ Lambda"]
  subgraph eks["④ Amazon EKS (cost gate)"]
    inf["model server"]
    rep["reports pod"]
  end
  inf -- "⑤ Pod Identity" --> s3m[("S3: models/")]
  rep -. 403 .-x s3m
  partner["Partners"] --> exp["⑥ Express Mode"]
  ecr --> claims & rates & inf & exp
```

**Separate paths:** the teams share the registry and nothing else. No team's role can read another team's data.

## 4. Services

| Service | Job here | What it stops | The one setting | Role |
|---|---|---|---|---|
| Amazon ECR | one registry, with a cache for public images | a tested tag being replaced | immutable tags + a creation template | taught |
| Amazon ECS on Fargate | runs claims and rates all day | patching servers for one API | a task role per service, or none | taught |
| ECS Service Connect | lets services call each other by name | addresses copied into settings | client alias `rates` | taught |
| AWS Lambda | adds up a receipt when it arrives | paying for a server that waits | the S3 trigger | taught |
| Amazon EKS | runs a self-hosted model | an unofficial second cluster | `restricted` on the namespace | taught (cost gate) |
| EKS Pod Identity | a role for each pod | every pod sharing the server's role | one association per service account | taught |
| ECS Express Mode | an image in, an HTTPS address out | hand-made load balancers | two roles | taught |
| AWS CodeBuild | builds the images | images from a laptop | push to two repositories only | reused |
| Amazon Bedrock | one sentence for the customer | | one model in the task role | AI |

## 5. The decision: which runtime for which team

| | Lambda | ECS on Fargate | ECS Express Mode | EKS |
|---|---|---|---|---|
| Fits | short work that starts with an event | services that run all day | one web app, small team | teams that need Kubernetes itself |
| You look after | the code | the task definition | the image | the cluster version, nodes and add-ons |
| Idle cost | none | the running tasks | the tasks and a load balancer | the control plane and the nodes |
| Move on when | work gets long or constant | you need Kubernetes tools | you need your own deployment strategy | nobody uses what makes it Kubernetes |

Start on the left. Move right only when you can name the reason.

## 6. Design rules

- **Cached repositories are created by the first pull,** and only a creation template gives them settings. ([Templates](https://docs.aws.amazon.com/AmazonECR/latest/userguide/repository-creation-templates.html))
- **Whoever pulls first needs two extra permissions:** `ecr:CreateRepository` and `ecr:BatchImportUpstreamImage`. ([Permissions](https://docs.aws.amazon.com/AmazonECR/latest/userguide/pull-through-cache-iam.html))
- **Pod Identity works on Linux EC2 nodes** and needs its agent add-on. It doesn't need an OIDC provider. ([Pod Identity](https://docs.aws.amazon.com/eks/latest/userguide/pod-identities.html))
- **Close the instance metadata path,** or a pod can still use the node's role.
- **Express Mode makes ordinary resources** in your account, with no charge of its own, and its deployment strategy is fixed. ([Express Mode](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/express-service-overview.html))
- **Seen in the lab: a lifecycle rule that counts images surprises you.** Four tags were 68 images. Count tags, and preview first.
- **Seen in the lab: don't look up a new address too early.** The home router remembered "no such name" after the address worked everywhere else.

## 7. The AI features

- **A model we host (exhibit D):** Qwen2.5 0.5B on EKS, reading its file through Pod Identity.
- **A model AWS hosts (exhibit H):** the claims API calls Amazon Bedrock. It was throttled (quota 0), and the API answered with its own sentence.
- **No AI teammate, on purpose.** Choosing a runtime is a conversation with a team, not a prompt.

## 8. The stress test

Three things a hurried person might try. **Result (G):** a privileged pod was refused by the namespace rule. A pod without the client label got no connection to the model. A different image under the tested tag was rejected with `ImageTagAlreadyExistsException`.

## 9. Build phases and results (2026-12-25, us-east-1)

| Phase | Build | Exhibit | What happened |
|---|---|---|---|
| 1 | registry, cache, clean-up rules | A | the first pull created the repository with its rule; the preview removes 2 of 4 tags |
| 2 | claims and rates on ECS | B | 1850 for hail, from `rates`; an unknown type gets 400 |
| 2 | receipts on Lambda | C | 1850.50, 8.5 s after the upload |
| 2 | Bedrock from ECS | H | throttled; the API still answered |
| 3 | a model on EKS | D | control plane 8:44, nodes 1:57; model ready after 62 s |
| 3 | Pod Identity | E | read, 403, no credentials |
| 3 | stress test | G | three refusals |
| 4 | Express Mode | F | steady after 3.5 minutes, HTTPS answering |

The console view of the same run is in the lab's `guide/img/`.

## 10. The lab
Terraform (50 resources, plus 26 behind `enable_eks`), three small apps, Kubernetes files, `scripts/lab.py`, and a guide with every terminal and console screen.

## 11. To decide
- Private subnets with endpoints, or a NAT gateway: a cost question for production.
- Who may turn on EKS for a new team.

## 12. Sources
AWS documentation linked above, read 2026-12-25, and the [decision guide for containers](https://docs.aws.amazon.com/decision-guides/latest/containers-on-aws-how-to-choose/choosing-aws-container-service.html). Results: this lab's own run.
