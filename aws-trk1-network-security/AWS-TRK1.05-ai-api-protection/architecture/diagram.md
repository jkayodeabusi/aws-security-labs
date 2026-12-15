# Architecture · AWS-TRK1.05

The interactive diagram (play the request paths, step through the build) is
[solution-report.html](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.05-ai-api-protection/architecture/solution-report.html). The text view:

```text
Door 1 · the API
  customers / bots ──► CloudFront ──► WAF (edge web ACL: rate per IP, rate per key, bad inputs, core, Bot Control)
                          │ adds x-origin-verify
                          ▼
                   API Gateway (REST, keys, usage plan) ◄── regional web ACL: only with the origin header
                          ▼
                   inference Lambda ──► Bedrock (or labelled stand-in) ── EMF metric EstimatedCostUSD
                          │                                                   ▼
                          │                         CloudWatch alarm ──► SNS ──► breaker Lambda ──► usage plan throttle → floor
  WAF logs ──► Firehose ──► S3 ──► lab.py campaigns (code groups) ──► model writes the report ──► human approves

Door 2 · the notebooks
  research VPC 10.61.0.0/16 (no IGW) ── notebook host
        │ 0.0.0.0/0
        ▼
  Transit Gateway (spokes RT → inspection attachment, appliance mode)
        ▼
  inspection VPC 10.60.0.0/16: TGW subnet ─► Network Firewall (allow-list by SNI/Host, default drop) ─► NAT ─► IGW
  DNS Firewall on the research VPC: allow approved names, NXDOMAIN for *
  Network Access Analyzer: notebook ENI ─► any IGW, excluding paths through the firewall endpoint = must be empty

Option: GWLB endpoint ─► Gateway Load Balancer ─► GENEVE stand-in appliance (198.51.100.0/24 test traffic only)
Central policy: Network Security Manager (WAF policy, remediation off) · Firewall Manager (console only) · never Shield Advanced
```
