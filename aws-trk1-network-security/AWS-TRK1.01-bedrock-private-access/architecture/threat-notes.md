# AWS-TRK1.01: threat notes

A short STRIDE pass on the network path, plus the AI-specific risks this design does and does not address. The full threat model lives in Design Room B.

| Threat | Example at Halcyon | Control in this lab | Left for later |
|---|---|---|---|
| **Information disclosure:** data leaves over the internet | Assistant code (or a poisoned library) posts claim text to an outside server | No default route; SG egress only to endpoints and S3; optional VPC Block Public Access | Egress inspection and domain allow-lists (AWS-TRK1.05) |
| **Information disclosure:** right service, wrong resource | Compromised code uses the Bedrock endpoint to query another team's Knowledge Base or an unapproved model | Endpoint policies: this KB and approved models only; IAM is scoped the same way | Organisation-wide model controls with SCPs (AWS-TRK1.12) |
| **Information disclosure:** the S3 bucket reached another way | Stolen assistant credentials used from a laptop | Bucket policy denies the assistant role unless the request comes through the VPC endpoint (`aws:SourceVpce`) | Data perimeter with RCPs (AWS-TRK1.09) |
| **Information disclosure:** DNS used as a channel | Data encoded into DNS queries for an attacker's domain | Not blocked here: Route 53 Resolver answers public names | DNS Firewall (AWS-TRK1.05) |
| **Tampering:** network rules changed quietly | Someone adds a NAT route on a Friday | Terraform drift is visible; Flow Logs show new accepted egress; Reachability Analyzer re-run in verify | Config rules and auto-remediation (AWS-TRK2.08) |
| **Repudiation** | "The assistant never sent that" | Flow Logs (network); optional Bedrock invocation logging (content) | CloudTrail data events and Security Lake (AWS-TRK1.10) |
| **Denial of service** | Endpoint ENIs in one AZ fail | Endpoints in every AZ the app uses | Service quotas and throttling design (AWS-TRK1.04) |
| **Elevation of privilege** | Lambda role over-scoped | Role limited to the KB ARN and model ARNs | Access Analyzer policy checks (AWS-TRK1.06) |

## AI-specific
- **Prompt injection** in a claim document (OWASP LLM01) is **not** addressed by networking. It is AWS-TRK1.07's problem (Guardrails and AgentCore Policy). A private network keeps the data in; it doesn't make the model obey.
- **Sensitive data in prompts and logs** (LLM02): invocation logging captures prompt text, so the log group itself is now sensitive. Encryption with your own KMS key comes in AWS-TRK1.08.
- **Residency:** a cross-Region inference profile can process prompts in other regions. That is a policy decision, not a networking one (Design Room A).
