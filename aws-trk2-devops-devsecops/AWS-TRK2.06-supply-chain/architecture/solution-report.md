# AWS-TRK2.06 · Securing the AWS Software Supply Chain: Signing, Scanning and Secrets

**Solution report** · status: built, tested and torn down 2026-12-25 (us-east-1) · results are real lab output (exhibits A–I)

| | |
|---|---|
| **Company** | Halcyon Mutual, an insurer (fictional) |
| **Who asks (The Hearing)** | the CISO. Inner shape: escape room, the backdoor tries every way in |
| **The problem** | a library that thousands of companies trust gets a backdoor. It could be ours tomorrow |
| **What must stay true** | nothing runs in production unless our own build signed it, and we can take that back |
| **Track and tags** | Track 2 · Block E (Secure the Chain, Run and Recover) · DevOps + Security |

---

## 1. The business scenario

Halcyon's claims service is mostly other people's code. The CISO asks:

> A bad part is going to reach us one day. Show me every way it can get in, and what's standing there. And when something we signed turns out to be bad, how do we take it back?

## 2. One commit's journey

1. **The build asks for a package.** CodeArtifact is the only door. Our own package names can't come from the public side.
2. **The gate reads the commit.** It looks for keys, sends the parts list to Amazon Inspector, and proves that it can't sign.
3. **The build makes the image and the function.** Only this step's role can sign.
4. **Lambda takes the function** only if our profile signed it.
5. **The cluster takes the image** only from our registry, and only with a valid signature.
6. **The function reads its token** from Secrets Manager when it runs.

## 3. Architecture

```mermaid
flowchart LR
  pypi["Public PyPI"] --> ca["① CodeArtifact"] --> gate["② Gate, can't sign"]
  commit["Commit"] --> gate -- parts list --> insp["Amazon Inspector"]
  gate -- passed --> build["③ Build and sign"] --> ecr["Amazon ECR<br/>managed signing"]
  signer["AWS Signer"] --> ecr
  build -- signed zip --> fn["④ AWS Lambda"]
  ecr --> adm["⑤ Amazon EKS admission"] --> pod["Claims service"]
  signer -. revoked? .-> adm
  sm["⑥ Secrets Manager"] --> fn
```

**Separate paths:** the step that decides can't sign, and the step that signs only runs after the decision.

## 4. Services

| Service | Job here | What it stops | The one setting | Role |
|---|---|---|---|---|
| AWS CodeArtifact | the one door for packages | a public package with our name | origin controls: Publish / Upstream | taught |
| Amazon Inspector (SBOM scan) | checks the parts list | known holes and known malware | which findings block | taught |
| IAM Access Analyzer | proves what a policy can't do | a gate that could sign | the custom check "access not granted" | taught |
| AWS Signer | the profiles everybody trusts | code from an unknown maker | two profiles, one per kind of package | taught |
| Amazon ECR managed signing | signs an image as it's pushed | a forgotten signing step | the rule: which repositories | taught |
| AWS Lambda code signing | checks at the door | a zip changed after the build | Enforce, not Warn | taught |
| Amazon EKS admission (Kubernetes policy + Kyverno) | checks at the door | an image that isn't ours or isn't signed | deny when there's no answer | taught |
| AWS Secrets Manager | keeps the token | a token in code or settings | who may read it | taught |
| CodePipeline, CodeBuild, S3, CloudWatch Logs | the pipeline | | | reused |
| Amazon Bedrock | a short review of the change | | advisory only | AI |

## 5. The decision: what blocks, and where do we check?

| | Block | Advise |
|---|---|---|
| Secrets | a key with a known shape | a string that looks random |
| Parts | malware; critical or high **with a fix** | everything else |
| AI review | never | always |

A gate that blocks false alarms gets switched off. So block what's certain and serious, and count the rest.

**Sign at build, verify at deploy.** Signing alone stops nothing. The check at the door is what makes the signature worth something.

## 6. Design rules

- **Our package names can't come from outside.** ([Origin controls](https://docs.aws.amazon.com/codeartifact/latest/ug/package-origin-controls.html))
- **ECR signs with the rights of whoever pushes.** So give the signing permission to one role. ([Managed signing](https://docs.aws.amazon.com/AmazonECR/latest/userguide/managed-signing.html))
- **Lambda: Enforce blocks, Warn only counts.** ([Code signing](https://docs.aws.amazon.com/lambda/latest/dg/configuration-codesigning.html))
- **Prove the rights, don't just read the policy.** ([Custom policy checks](https://docs.aws.amazon.com/IAM/latest/UserGuide/access-analyzer-custom-policy-checks.html))
- **No answer means no.** If the checker is down, the cluster starts nothing new. Run two copies in production.
- **Rehearse the revocation.** ([Signer revocation](https://docs.aws.amazon.com/signer/latest/developerguide/revocation.html))
- **Keep the secret out of Terraform's state** with a write-only value. ([Write-only arguments](https://developer.hashicorp.com/terraform/language/manage-sensitive-data/write-only))

## 7. The AI features

- **AI as the asset:** the prompt ships inside the signed zip. Changing one sentence breaks the signature (F).
- **AI as the teammate:** a model on Amazon Bedrock reviews the change and can't stop or start anything. **Not seen working:** the account's Bedrock quota was 0, so it answered `ThrottlingException`, and the release went on without it.

## 8. The stress test

Everything passed, the image was signed, and it ran. Then we find out that it's bad. **Result (H):** after `revoke`, the cluster refused the same image: "the signature was revoked". It doesn't stop pods that already run.

## 9. Build phases and results (2026-12-25, us-east-1)

| Phase | Build | Exhibit | What happened |
|---|---|---|---|
| 1 | CodeArtifact, the gate | A, B, C, E | backdoor, old library and leaked key stopped before anything was built |
| 2 | the build and the two profiles | D | clean release signed in 2 min 35 s |
| 3 | Lambda code signing, Secrets Manager | F, I | changed zip refused; a new token without a release |
| 4 | EKS, the checker, the rules | G, H | only the signed image started; after the revocation it didn't |

The console view of the same run is in the lab's `guide/img/`.

## 10. The lab
Terraform (31 resources, 26 more with the cluster), one gate script with unit tests, two Kubernetes files, `scripts/lab.py`, and a guide with every terminal and console screen. Cost gate: `enable_eks`.

## 11. To decide
- Who may accept a finding, and for how long.
- How to find the pods that run a revoked image. The lab doesn't do that.
- When to move off the pinned Kyverno version. The next one needs a different kind of rule.

## 12. Sources
AWS, Kubernetes and Terraform documentation linked above, read 2026-12-25 · [MAL-2026-2144](https://osv.dev/vulnerability/MAL-2026-2144), the malware record for `litellm`. Results: this lab's own run.
