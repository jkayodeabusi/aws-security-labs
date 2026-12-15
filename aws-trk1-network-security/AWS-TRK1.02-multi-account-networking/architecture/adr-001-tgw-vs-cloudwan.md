# ADR-001: Cloud WAN for the group backbone, VPC Lattice for app-to-app traffic

**Status:** accepted (fictional, Halcyon Mutual, AWS-TRK1.02) · **Date:** 2026-12-14

## Context
After the acquisition the group has about forty accounts in three Regions (two US, one Europe), two companies' worth of environments, and one overlapping range (10.40.0.0/16 on both sides). The CTO wants dev kept away from prod everywhere, changes previewed before they go live, and the AI claims agent's tools reachable only by the agent.

## Options: the backbone
| | Transit Gateway (one per Region, peered) | AWS Cloud WAN |
|---|---|---|
| Hub charge | none | $0.50 per core network edge-hour (≈ $365/month each; three Regions ≈ $1,095/month) |
| Attachments | ~$0.05 per attachment-hour | hourly per attachment (Region-dependent) |
| Data processing | $0.02/GB | $0.02/GB |
| Segments | route tables per TGW, kept in step by hand across Regions | one policy document; segments are global |
| Change preview | none built in | change sets + Policy Dry Run |
| Onboarding | attach + associate + propagate per Region | tag the attachment; the attachment policy places it |

## Options: app-to-app
| | AWS PrivateLink (endpoint service) | Amazon VPC Lattice |
|---|---|---|
| Shape | one service → one consumer VPC, a private door | many services ↔ many consumers in a service network |
| Overlapping ranges | fine | fine |
| Auth | network + endpoint policy | IAM auth policy on every request (SigV4), per service |
| Cost (us-east-1) | ~$0.01 per endpoint ENI-hour + $0.01/GB | ~$0.025 per service-hour + $0.025/GB, first 300k requests/hour free |

## Decision
- **Backbone: Cloud WAN**, because there are three Regions and two companies' segments, and the CTO wants one policy and a preview before every change. With one or two Regions, a Transit Gateway would be the simpler and cheaper answer.
- **Inside one Region today: Transit Gateway** stays for the home Region's existing attachments while the move to Cloud WAN happens.
- **App layer: VPC Lattice** for service-to-service calls across teams and accounts, including the overlapping range. **PrivateLink** stays for single partner-facing services (see AWS-TRK1.01's broker endpoint service).

## Consequences
- The edge charge is a fixed cost of about $1,100 a month before any traffic.
- Every service caller must sign requests (SDKs do it; legacy apps need a proxy or re-addressing).
- Prod onboarding needs a person to accept attachments: slower, on purpose.
- The overlapping range remains a debt for IP-level traffic. Re-address the rival's 10.40.0.0/16 from the IPAM plan within the year.
