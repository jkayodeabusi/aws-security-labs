# ADR-001: Interface endpoints instead of a NAT gateway for the claims assistant

**Status:** accepted · **Episode:** AWS-TRK1.01 · **Date:** 2026-12-13

## Context
The claims assistant sends claim text and prompts to Bedrock. Legal's requirement: *no packet may cross the public internet, and the assistant must not be able to reach anything except approved AWS services.* Halcyon's old design sent everything out through a NAT gateway.

## Options
| | A. NAT gateway (old design) | B. Interface + gateway endpoints (chosen) |
|---|---|---|
| Path to Bedrock | Public endpoint, through NAT and the IGW | Private IPs in the VPC (PrivateLink) |
| Path to *anything else* | Yes: the whole internet | None |
| Policy on the path | No (only security groups and an optional firewall) | Yes: an endpoint policy per service |
| Fixed cost, 2 AZs* | 2 NAT × $0.045/h ≈ **$65.70/month** | 2 endpoints × 2 ENIs × $0.01/h ≈ **$29.20/month** |
| Per-GB cost* | $0.045/GB processed | $0.01/GB processed (S3 gateway endpoint: $0) |

\* Rates taken from the AWS VPC and PrivateLink pricing pages on 2026-12-13. The NAT rate is the page's US East example. Check the Pricing Calculator for your region.

## Break-even
Each extra interface endpoint adds about $14.60/month over two AZs. The cost alone favours NAT only when Halcyon needs many AWS services and moves little data:

`endpoints are cheaper while  14.60 × N + 0.01 × GB  <  65.70 + 0.045 × GB`

- With 1 GB/month, endpoints win up to **4 services**.
- With 1,000 GB/month, endpoints win up to **6 services** (the cheaper per-GB rate pays for more endpoints).

## Decision
**B.** At 2 services, endpoints cost less at every traffic level. More importantly, B removes the path to the internet entirely, and only B can put a policy on the path. Cost doesn't decide this one: the requirement does.

## Consequences
- Every new AWS service the assistant needs is a deliberate change: a new endpoint and its policy. That is a feature, not friction.
- Endpoint DNS depends on `enableDnsSupport` and private DNS. Hybrid DNS for on-prem callers comes in AWS-TRK1.03.
- If Halcyon later needs 10+ services in many VPCs, revisit this. Centralised endpoints in a shared VPC (AWS-TRK1.02) change the maths, and Design Room A prices that option.
- Cross-Region inference profiles (`us.`/`eu.` model IDs) can process prompts in other regions. The network stays private, but residency is a separate decision, debated in Design Room A.
