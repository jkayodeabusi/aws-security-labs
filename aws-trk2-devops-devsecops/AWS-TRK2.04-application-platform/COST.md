# What this lab costs

Prices change, so check the pricing pages before you run it. What matters is **what bills while it's idle**.

| Resource | Bills | Notes |
|---|---|---|
| EKS control plane | per hour | only with `enable_eks = true` ([pricing](https://aws.amazon.com/eks/pricing/)) |
| 2 × t3.medium nodes | per hour | only with `enable_eks = true`; plus their disks |
| 2 load balancers | per hour | the lab's own, and the one Express Mode makes |
| Fargate tasks (2 small, plus the portal) | per second while running | [pricing](https://aws.amazon.com/fargate/pricing/) |
| Public IPv4 addresses | per hour | tasks, nodes and load balancers have them, so the lab needs no NAT gateway |
| Lambda, S3, ECR, CodeBuild | per use | small for one run |

**Cost gate:** `enable_eks` is `false` by default. Teams 1, 2, 3 and 5 work without it.

**Tear down the same day:** `python scripts/lab.py cleanup`, then `terraform destroy`.

**In production, not here:** private subnets with endpoints or NAT, HTTPS on your own load balancer, and more than one task per service. They cost more, and they aren't what this lab teaches.
