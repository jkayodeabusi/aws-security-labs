# What this lab costs

Prices change, so check the pricing pages before you run it. What matters is **what bills while it's idle**.

| Resource | Bills | Notes |
|---|---|---|
| 2 × t3.micro servers | per hour | plus their disks and public IPv4 addresses |
| AWS Config recorder | per recorded change and per rule check | it records **one** resource type, so it's cents ([pricing](https://aws.amazon.com/config/pricing/)) |
| AWS Ops Agent | per second of work, after the free trial | nothing while idle; off by default ([pricing](https://aws.amazon.com/devops-agent/pricing/)) |
| CloudWatch alarm | per month | one alarm |
| Automation, Pipes, SQS, Lambda, Scheduler, OpsCenter | per use | small for one run |
| Patch Manager, Session Manager, License Manager | no extra charge for EC2 servers | you pay for the servers |

**Cost gate:** `enable_ops_agent` is `false` by default.

**Tear down the same day:** `python scripts/lab.py cleanup`, then `terraform destroy`.

**In production, not here:** an AWS Config recorder for every resource type, servers in private subnets with VPC endpoints for Systems Manager, and a paid pager. They cost more, and they aren't what this lab teaches.
