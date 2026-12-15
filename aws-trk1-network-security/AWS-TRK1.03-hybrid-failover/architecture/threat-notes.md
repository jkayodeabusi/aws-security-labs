# Threat notes · AWS-TRK1.03

| Threat | Where | Control in the lab | Gap / next step |
|---|---|---|---|
| Someone reads the VPN pre-shared keys | Terraform state, the router's user data, `/etc/swanctl` on the router | State and tfvars are gitignored; the swanctl file is mode 600; EC2 user data needs `ec2:DescribeInstanceAttribute` | Production: certificate-based authentication (Private CA) or keys from Secrets Manager |
| A spoofed peer tries IKE | the router's public IP | Security group allows UDP 500/4500 only from the two AWS tunnel endpoints; IKE identities pinned to the EIP and the AWS outside IPs | — |
| DNS answers for halcyon.internal are forged | Resolver → data-centre DNS | Forwarding goes over the encrypted tunnel to one fixed IP; the outbound endpoint's security group allows DNS only to 172.16.0.0/16 | DNSSEC isn't used on internal zones |
| The data centre queries more of AWS than it should | inbound endpoint | Inbound security group accepts DNS only from 172.16.0.0/16 | Resolver DNS Firewall on the inbound path (AWS-TRK1.05 covers DNS Firewall) |
| Lookups nobody can account for | both VPCs | Resolver query logs to CloudWatch Logs (7-day retention in the lab) | Longer retention and a central log account in production |
| Traffic silently leaves Direct Connect for the VPN | transit gateway routing | Same prefixes on both paths; AS-path prepend on tunnel 2 | Alarm on the VPN's TunnelState and on route changes |
| The failover is assumed, not tested | operations | `scripts/failover.sh` measures it; the timeline cites every log line | Schedule the test, don't wait for the carrier |
| The AI invents a cause | failover write-up | Code builds the timeline; the model may only cite line IDs; if Bedrock refuses, the code timeline stands alone | A reviewer signs off the write-up |
| Archive documents leak from the copy | S3 archive bucket | Block Public Access, encryption, sync role can only PutObject under `archive/` | Bucket policy pinned to the S3 gateway endpoint, as in AWS-TRK1.01 |
