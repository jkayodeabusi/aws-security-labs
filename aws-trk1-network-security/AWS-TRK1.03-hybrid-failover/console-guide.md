# Console click-through · AWS-TRK1.03

This builds the same lab by hand in the AWS console (us-east-1). Terraform is faster; this guide shows where everything lives. Clean up with section 9 when you're done.

## 1. The simulated data centre
1. **VPC → Create VPC → VPC only:** name `halcyon-dc`, IPv4 CIDR `172.16.0.0/16`.
2. **Subnets → Create subnet:** `172.16.1.0/24` in the first AZ. **Internet gateways → Create**, attach it to `halcyon-dc`, then add route `0.0.0.0/0 → igw` to the VPC's route table.
3. **EC2 → Network interfaces → Create:** in that subnet, private IP `172.16.1.10`. Then **Actions → Change source/dest check → off**.
4. **EC2 → Elastic IPs → Allocate**, then **Associate** it with that network interface. Note the IP: it becomes the customer gateway.

## 2. The transit gateway and the VPN
1. **VPC → Transit gateways → Create:** Amazon side ASN `64520`. Keep default route table association and propagation on, and VPN ECMP on.
2. **Customer gateways → Create:** BGP ASN `65010`, IP address = the Elastic IP.
3. **Site-to-Site VPN connections → Create:**
   - Target gateway type **Transit gateway**; Routing **Dynamic (requires BGP)**.
   - Tunnel 1 inside CIDR `169.254.21.0/30`, tunnel 2 `169.254.22.0/30`. Set your own pre-shared keys or let AWS generate them.
   - Under **Tunnel options → Tunnel activity log**, turn logging on for both tunnels to a log group `/halcyon/vpn-tunnels`.
4. When it's **Available**, choose **Download configuration** (vendor *Strongswan*, IKEv2). It holds the outside IPs, inside IPs and keys for each tunnel.

## 3. The router
1. **EC2 → Launch instance:** Ubuntu Server 24.04 LTS (arm64), `t4g.small`. Under **Network settings → Advanced**, attach the network interface from 1.3. The IAM instance profile needs `AmazonSSMManagedInstanceCore`.
2. **Security group:** allow UDP 500 and UDP 4500 from the two tunnel outside IPs only.
3. Connect with **Session Manager** and set up strongSwan (swanctl, one connection per tunnel with `if_id` 1 and 2), FRR (`router bgp 65010`, both neighbors, AS-path prepend on tunnel 2), dnsmasq and the archive. The exact files are in [terraform/templates/router.sh.tftpl](terraform/templates/router.sh.tftpl).
4. **VPC → Site-to-Site VPN connections → Tunnel details:** both tunnels **Up**, each with **1 BGP route**.

## 4. The claims VPC
1. **Create VPC** `halcyon-claims`, `10.40.0.0/16`, with two private subnets: `10.40.10.0/24` and `10.40.11.0/24` in two AZs. No internet gateway.
2. **Transit gateway attachments → Create:** VPC type, both subnets.
3. Add route `172.16.0.0/16 → the transit gateway` to the claims route table.
4. **Transit gateway route tables → the default one → Routes:** `172.16.0.0/16` propagated from the VPN attachment.

## 5. Direct Connect (configuration only)
1. **Direct Connect → Direct Connect gateways → Create:** ASN `64512`.
2. **Gateway associations → Associate gateway:** the transit gateway, allowed prefixes `10.40.0.0/16`. It takes 10–20 minutes. The association is billed as a transit gateway attachment.
3. **The transit VIF needs a connection,** so look at it but don't create it. **Virtual interfaces → Create → Transit**: connection, VLAN, your BGP ASN `65010`, the Direct Connect gateway, and BFD on the router. With it live, the transit gateway prefers the Direct Connect route over the VPN route for the same prefix.

## 6. Hybrid DNS
1. **Route 53 → Resolver → Outbound endpoints → Create:** in the claims VPC, both subnets. Its security group allows DNS (UDP and TCP 53) out to `172.16.0.0/16` only.
2. **Rules → Create rule:** Forward, domain `halcyon.internal`, target `172.16.1.10:53`, outbound endpoint from step 1, associated with the claims VPC.
3. **Inbound endpoints → Create:** in the claims VPC, with IPs `10.40.10.53` and `10.40.11.53`. Its security group allows DNS in from `172.16.0.0/16`.
4. **Hosted zones → Create:** private zone `aws.halcyon.internal`, associated with the claims VPC. Add `claims-api` A `10.40.10.100`.
5. **Query logging → Configure:** destination a CloudWatch log group, VPCs = claims (and dev, after step 7).
6. **Check:** in Session Manager on the router, run `dig @172.16.1.10 claims-api.aws.halcyon.internal`. The answer comes from the inbound endpoint over the VPN.

## 7. Forty accounts, one DNS setup
1. **Create VPC** `halcyon-dev`, `10.45.0.0/16`, with two private subnets. **Don't** give it a route to the data centre or any rule of its own.
2. **Route 53 → Profiles → Create profile:** add the forwarding rule and the private zone as resources, then **associate** the dev VPC.
3. **RAM → Create resource share:** resource type *Route 53 Profiles*, choose the Profile, add an account or your Organization as principal.
4. **Check:** a Lambda function in the dev VPC (code in [app/probe.py](app/probe.py), event `{"mode":"resolve"}`) resolves `archive.halcyon.internal` to `172.16.1.10`, even though the dev VPC has no route to the data centre. The forwarding happens at the outbound endpoint.

## 8. The stress test
1. Create the claims reader Lambda ([app/probe.py](app/probe.py)) in the claims VPC. Its security group allows TCP 8080 out to `172.16.0.0/16`. Invoke it with `{"mode":"loop","seconds":150}`.
2. About 20 seconds in, cut tunnel 1 on the router (Session Manager):
   `sudo iptables -I INPUT -s <tunnel-1-outside-ip> -j DROP; sudo iptables -I OUTPUT -d <tunnel-1-outside-ip> -j DROP`
3. Watch **Site-to-Site VPN → Tunnel details**: tunnel 1 goes **Down** and the reads come back on tunnel 2. The Lambda's result and its log show the gap.
4. Restore it: run the same commands with `-D` in place of `-I`.

## 9. Clean up (in this order)
Profile association and RAM share → Profile → query logging config → Resolver rule association and rule → inbound and outbound endpoints → hosted zone (delete within 12 hours and it isn't charged) → Lambda functions → Direct Connect gateway association, then the gateway → VPN connection → customer gateway → transit gateway attachments → transit gateway → EC2 instance → Elastic IP (release it) → network interface → VPCs.
