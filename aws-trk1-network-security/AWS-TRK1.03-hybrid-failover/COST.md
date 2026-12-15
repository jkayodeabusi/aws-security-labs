# Cost · AWS-TRK1.03

Prices are US East (N. Virginia) list prices from the AWS pricing pages, checked on 2026-12-14. Check them again before you deploy: they change.

| Line | Rate | In this lab | Per hour |
|---|---|---|---|
| Route 53 Resolver endpoints | $0.125 per IP (ENI) per hour | outbound 2 + inbound 2 | $0.50 |
| Route 53 Profiles (`enable_profile`) | $0.75 per hour per account, up to 100 Profile-VPC associations | 1 association | $0.75 |
| Site-to-Site VPN | per connection-hour (about $0.05; the pricing page only quotes the rate by example) | 1 connection, 2 tunnels | ≈ $0.05 |
| Transit Gateway attachments | per attachment-hour (about $0.05, by example); a partial hour is a full hour | claims VPC + VPN (+ Direct Connect gateway) | ≈ $0.10–0.15 |
| Public IPv4 address | $0.005 per hour | router | $0.005 |
| EC2 t4g.small | about $0.0168 per hour | router | ≈ $0.02 |
| Private hosted zone | $0.50 per month; **not charged if deleted within 12 hours** | 1 | $0 |
| Direct Connect gateway | no charge listed; its transit gateway association is a billed attachment | `enable_dx_resources` | (in the attachments line) |
| Lambda, S3, CloudWatch Logs, query logs | Route 53 doesn't charge for query logs; CloudWatch ingestion does (cents) | | < $0.01 |
| Bedrock Knowledge Base (`enable_archive_kb`) | embedding tokens for 3 short documents; S3 Vectors storage | | < $0.01 |

**Total: about $1.45 an hour with every option on, about $0.70 without the Profile.** A two-hour run costs about $3.

Not in the lab, on purpose:
- **A Direct Connect connection or transit VIF:** port-hours plus a physical circuit at a Direct Connect location. The gateway association shows the configuration; [console-guide.md](console-guide.md) shows the VIF settings.
- **A second VPN or a second Direct Connect** for 99.99%: the Resiliency Toolkit's maximum-resiliency model.

Run `scripts/teardown.sh` the same day.
