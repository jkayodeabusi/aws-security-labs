# What this lab costs

Prices change, so check the pricing pages before you run it. What matters is **what bills while it's idle**. This lab bills by the hour in two Regions.

| Resource | Bills | Notes |
|---|---|---|
| 2 Application Load Balancers | per hour and per use | one in each Region ([pricing](https://aws.amazon.com/elasticloadbalancing/pricing/)) |
| 4 small EC2 servers (3 + 1) | per second | six while the plan is active ([pricing](https://aws.amazon.com/ec2/pricing/on-demand/)) |
| ARC Region switch | per plan and month | about $70 for a whole month, the largest single line ([pricing](https://aws.amazon.com/application-recovery-controller/pricing/)) |
| Fault Injection Service | per action and minute | an experiment that runs 20 minutes costs more than one that runs 1. Stop them: `lab.py stop` ([pricing](https://aws.amazon.com/fis/pricing/)) |
| DynamoDB global table | per write, in each Region | cents for one run |
| Route 53 zone | per month | deleted within 12 hours: check the pricing page for the rule |
| **Gate** `enable_aurora_global` | per hour, two clusters | Aurora Serverless v2, at least 0.5 capacity units in each Region |
| **Gate** `enable_drs` | per server and hour, plus a replication server, its disk and snapshots | the replication server is an extra EC2 instance that DRS starts for you |

**A full month** of the design itself (list prices, one small server standing for a whole fleet): pilot light $135.67, warm standby $142.44, active-active $155.98. Run `python scripts/lab.py price`.

**Tear down the same day:** `python scripts/lab.py cleanup`, then `terraform destroy` with the same gates you used for `apply`. `cleanup` comes first: DRS starts servers, disks and snapshots that Terraform doesn't know about.

**In production, not here:** a real domain with a certificate, large servers, and quotas in the second Region that are as high as in the first one. Ask for those early.
