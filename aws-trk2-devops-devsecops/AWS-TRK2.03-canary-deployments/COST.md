# Cost · AWS-TRK2.03

Expected: **well under $5** for a same-day run, but this lab does run servers. Two load balancers and up to seven small instances bill by the hour, so tear it down when you finish.

| Item | How it bills | Here |
|---|---|---|
| Application Load Balancers | per hour + LCU | 2 (one shared by servers and containers, one from Beanstalk) |
| EC2 | per second | 4 × t3.micro (5 during a refresh), 1–2 × t3.micro for Beanstalk, 1 × t3.small while Image Builder runs |
| Fargate | vCPU + memory per second | 2 tasks of 0.25 vCPU / 0.5 GB (4 during a release) |
| Public IPv4 addresses | per hour each | one per instance, task and load balancer node |
| EBS + the golden image's snapshot | per GB-month | small root volumes; `lab.py cleanup` deletes the snapshot |
| Lambda, CodeDeploy (for Lambda and EC2), Image Builder, Auto Scaling, Elastic Beanstalk | Lambda per request; the others have no charge of their own | a few thousand invocations |
| AppConfig | per configuration request and per configuration received | the agent caches, so a few hundred |
| CloudWatch alarms and logs | per alarm-month, per GB | 3 alarms, 1-day log retention |
| Bedrock (`summary`, `advise`) | per token | two short calls, if your quota allows them |

There's no NAT gateway. Prices: [Elastic Load Balancing](https://aws.amazon.com/elasticloadbalancing/pricing/), [EC2](https://aws.amazon.com/ec2/pricing/on-demand/), [Fargate](https://aws.amazon.com/fargate/pricing/), [AppConfig](https://aws.amazon.com/systems-manager/pricing/). Check before quoting.
