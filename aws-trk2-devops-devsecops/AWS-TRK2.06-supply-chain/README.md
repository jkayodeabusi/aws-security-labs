# AWS-TRK2.06 · Securing the AWS Software Supply Chain: Signing, Scanning and Secrets

**Interactive report:** [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk2-devops-devsecops/AWS-TRK2.06-supply-chain/architecture/solution-report.html) · **Click-through guide:** [guide/click-through.md](guide/click-through.md) · **Status:** built, tested and torn down 2026-12-25 (us-east-1)

> [!NOTE]
> The backdoored package in this lab is **never downloaded or installed**. The gate reads its name and version from a list, and stops there. The access key it finds is made up on the spot and never worked.

## The case
Halcyon Mutual (a fictional insurer) uses an open-source library that thousands of companies use. One morning, a new version of it carries a backdoor. The CISO asks: **if a bad part gets into our software, prove that it can't reach production. And if something we signed turns out to be bad, how fast can we take it back?**

## First, the words
- **Supply chain:** everything that goes into your software and that you didn't write: libraries, base images, build tools.
- **SBOM (software bill of materials):** the parts list. Every library, with its version.
- **CVE:** the public number of a known security hole.
- **Signature:** proof of who made a file, and that nobody changed it since. A changed byte breaks it.
- **Signing profile:** in AWS Signer, the name that a verifier trusts.
- **Dependency confusion:** somebody publishes a public package with the same name as your private one, and your build takes the wrong one.
- **Admission control:** a check that Kubernetes makes before it starts anything.

## What you build

| The way in | What closes it | When |
|---|---|---|
| A public package with our name | CodeArtifact origin controls | download |
| A key left in the code | `detect-secrets` in the gate | before the build |
| A library with a hole, or a backdoor | an SBOM checked by Amazon Inspector | before the build |
| A pipeline step that signs what it likes | IAM Access Analyzer proves that the gate can't sign | before the build |
| A function changed after the build | Lambda code signing | deploy |
| An image that didn't come from our build | ECR managed signing + a check in Amazon EKS | deploy |
| A signed image that turns out to be bad | AWS Signer revocation | after the release |
| A token in the code or in a setting | AWS Secrets Manager, read when the code runs | run time |

## Before you start
- Terraform 1.9 or later, Python 3.11 or later with `boto3`, the AWS CLI, and credentials for a **sandbox** account in `us-east-1`. No Docker and no `kubectl` needed.
- Your own public IP address, for `allowed_cidr`. Only that address can reach the Kubernetes API.
- Read [COST.md](COST.md). The cluster is off by default.

## Deploy
```bash
cd terraform
cp terraform.tfvars.example terraform.tfvars   # your address; enable_eks = true for the cluster part
terraform init
terraform apply                                # 31 resources; the cluster adds 26 and about 14 minutes
cd ..
python scripts/lab.py signing                  # from now on, every image pushed to .../app is signed
python scripts/lab.py release clean
```

## Prove it

| Check | Command | Expected |
|---|---|---|
| A clean commit | `release clean` | gate passes, image and function are signed |
| A known hole | `release vulnerable` | stopped at the gate |
| A backdoor | `release backdoor` | stopped: malware in the parts list |
| A key in the code | `release secret` | stopped; the value isn't printed |
| Same name, two places | `confusion` | our name can't come from public PyPI |
| One changed sentence | `tamper` | Lambda refuses the zip, and an unsigned one |
| A new token | `rotate` | the function uses it, with no release |
| The cluster | `cluster`, then `deploy signed`, `deploy unsigned`, `deploy public` | only the signed one starts |
| Who may ask the checker | `stranger` | another pod gets no connection |
| Take it back | `revoke` | the same image is refused |

### What the test run showed (2026-12-25)
| Exhibit | Check | Result |
|---|---|---|
| A | The backdoor (`litellm` 1.82.8) | **stopped in about a minute:** 2 malware findings. Nothing was built |
| B | An old library | stopped: CVE-2018-18074 in `requests` 2.19.1 |
| C | A key in the code | stopped: file and line shown, value not shown |
| D | The clean commit | passed; image signature COMPLETE; function signed; 2 min 35 s in all |
| E | Our package name | publish here ALLOW, take from public PyPI BLOCK |
| F | One sentence changed in a signed zip | refused by Lambda; so was a zip nobody signed |
| G | Three images | signed: Running. The same bytes unsigned: refused. From a public registry: refused |
| H | Signature withdrawn | the same image that ran before: **refused, "the signature was revoked"** |
| I | A new partner token | the next run used it, with no release |

> [!NOTE]
> The gate also asks a model on Amazon Bedrock for a short review. In our account the model answered `ThrottlingException` (new accounts can have a Bedrock quota of 0). The gate printed that and went on, because the review only advises.

## Troubleshooting
| You see | Do this |
|---|---|
| `no review (ThrottlingException)` | Normal on an account without Bedrock quota. Ask for more in Service Quotas. The release doesn't depend on it. |
| `terraform destroy` ends with a CodeArtifact conflict (409) | Run it again. The repository was still being deleted. |
| Kubernetes API: connection timed out | Your address changed. Update `allowed_cidr` and apply. |
| `deploy signed` says "no answer from the checker" | Wait half a minute after `cluster`. If you changed its IAM role, delete the checker's pod, so that it starts with the new role. |
| The signature stays `IN_PROGRESS` | It's normally done within a few seconds of the push. The build waits up to a minute. |
| A finding you accept blocks you | Don't switch the gate off. Fix the version, or write the exception down with an end date. |

## Clean up
```bash
python scripts/lab.py cleanup
terraform -chdir=terraform destroy
```
Run `cleanup` first. The registry's signing rule wasn't made by Terraform.
