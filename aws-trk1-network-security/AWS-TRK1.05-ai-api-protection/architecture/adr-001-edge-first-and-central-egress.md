# ADR-001 · Stop abuse at the edge, inspect egress in one place

**Status:** accepted (lab) · **Episode:** AWS-TRK1.05

## Context
ObttivityAI sells a hosted inference API. Two things cost it money or trust:
1. **Door 1, denial of wallet.** Every request that reaches the model costs tokens. A bot with a stolen key, a scraper or a probe can spend thousands of dollars without taking the service down.
2. **Door 2, data leaving through the research notebooks.** Notebooks hold customer prompts used for evaluation. A notebook that can reach any host on the internet can upload them anywhere.

## Decision
- **Door 1: edge-first.** CloudFront is the only way in. AWS WAF on CloudFront rate-limits per IP and per API key, drops known-bad inputs, and runs Bot Control (Common, with HTTP-library signals set to count, because paying customers are SDKs). A regional web ACL on API Gateway refuses anything without CloudFront's secret origin header, which closes the side door. A spend alarm on the *estimated* cost metric trips a circuit breaker that throttles the API to a floor, never to zero.
- **Door 2: central egress firewall.** The research VPC has no internet gateway. Its default route goes to a transit gateway, then an inspection VPC (appliance mode on), then AWS Network Firewall with a strict-order domain allow-list (TLS SNI and HTTP Host), and only then NAT and the internet. Route 53 Resolver DNS Firewall answers only approved names (NXDOMAIN for the rest). Network Access Analyzer proves no path skips the firewall.

## Options considered
| Option | Why not (here) |
|---|---|
| Throttle in the Lambda / API Gateway only | The model call is already paid for by the time the code sees the request. Usage plans don't stop a key that is shared by a bot. |
| AWS Shield Advanced | $3,000/month with a 1-year commitment. Shield Standard already covers L3/L4 on CloudFront; the risk here is L7 cost abuse, which WAF handles. |
| Security groups / NACLs for egress | They filter by IP, not by name. Bedrock's endpoints change IPs; pastebin-style hosts sit behind the same CDNs as approved ones. |
| Per-VPC Network Firewall | Works, but every new VPC needs its own endpoints and rules. One inspection VPC scales to many spokes with one policy. |
| Gateway Load Balancer + third-party appliance | Right when you must keep a vendor's IPS; shown as an option (`enable_gwlb_appliance`). More to run and patch. |
| AWS Firewall Manager | Needs AWS Organizations and costs $100 per policy per Region per month. Shown in the console guide. Network Security Manager is the newer central-policy service, shown with remediation off. |

## Consequences
- The edge must see the API key header to rate-limit per key: it does (custom key on `x-api-key`).
- TLS SNI filtering trusts the client's SNI; a client can lie about it. Pair it with DNS Firewall (it can't resolve the real name) and drop direct-to-IP TLS (no SNI match → dropped).
- One AZ in the lab. Production: one firewall endpoint per AZ, and per-AZ TGW subnets with appliance mode.
