# Halcyon Mutual: the world of the AWS series

_Halcyon Mutual is a **fictional** company. Any resemblance to a real insurer is accidental._

A mid-size property insurer moving its claims business onto AWS, with AI in the middle of it. Every episode is a complete, standalone case at Halcyon. You never need an earlier episode to follow one.

| What Halcyon has | Why it matters in the series |
|---|---|
| Claim files full of personal data | RAG and Knowledge Bases, data protection, Macie |
| An AI claims agent that can authorise payouts | Agent identity, guardrails, policy at the tool boundary |
| An on-prem claims mainframe | Direct Connect, VPN, hybrid DNS, migration |
| Brokers who send files over SFTP and want API access | Transfer Family, PrivateLink endpoint services |
| Regulators in three regions | Residency, governance, evidence |
| Storm days with 40× normal claim traffic | Edge, scale, resilience |
| A ransomware-shaped target on its back | Immutable backups, incident response |

## Address plan (Track 1)
| Range | Use |
|---|---|
| `10.40.0.0/14` | Halcyon's IPAM pool for the home region (AWS-TRK1.01) |
| `10.32.0.0/11` | The whole group, after the acquisition: one transit gateway route covers every Halcyon and rival range (AWS-TRK1.02) |
| `10.40.0.0/16` | Claims VPC (AWS-TRK1.01, .02, .03) |
| `10.44.0.0/16` | Shared services VPC (AWS-TRK1.02) |
| `10.45.0.0/16` | Dev VPC (AWS-TRK1.02; AWS-TRK1.03 gets its DNS through the Route 53 Profile) |
| `10.46.0.0/16` | Rival's quotes VPC after the acquisition (AWS-TRK1.02) |
| `10.47.0.0/16` | Rival's us-west-2 VPC (AWS-TRK1.02, Cloud WAN option) |
| `10.40.0.0/16` (again) | Rival's policy VPC: overlaps claims on purpose, reached only through VPC Lattice (AWS-TRK1.02) |
| `172.16.0.0/16` | Halcyon's data centre (AWS-TRK1.03; outside AWS, simulated by a VPC in the lab) |
| `169.254.21.0/30`, `169.254.22.0/30` | Site-to-Site VPN tunnel inside ranges (AWS-TRK1.03) |

New VPCs take their ranges from IPAM, so later episodes extend this table rather than picking numbers by hand.

## Naming
Resources are named `halcyon-<episode>-<thing>`, for example `halcyon-trk101-claims-assistant`, and tagged `Project=halcyon-mutual` and `Episode=AWS-TRK1.xx`.
