# AWS-TRK1.02 · Connecting AWS Accounts and Regions Securely: console click-through

The same end state as the Terraform, by hand, in US East (N. Virginia). Names follow `halcyon-trk102-<thing>`. Tag everything `Project=halcyon-mutual`, `Episode=AWS-TRK1.02`.

## 1. The VPCs
VPC console → *Create VPC* → **VPC only**, five times:

| Name | IPv4 CIDR | Tag `segment` |
|---|---|---|
| halcyon-trk102-claims | 10.40.0.0/16 | prod |
| halcyon-trk102-rival_policy | 10.40.0.0/16 | prod |
| halcyon-trk102-rival_quotes | 10.46.0.0/16 | prod |
| halcyon-trk102-dev | 10.45.0.0/16 | dev |
| halcyon-trk102-shared | 10.44.0.0/16 | shared |

For each: *Actions → Edit VPC settings* → enable **DNS resolution** and **DNS hostnames**. Create two subnets per VPC (x.x.10.0/24 in AZ a, x.x.11.0/24 in AZ b) and one route table associated with both. No internet gateway.

## 2. The Transit Gateway and its segments (lines 1 and 2)
1. VPC → **Transit gateways** → *Create*: ASN 64600; **untick** *Default route table association*, *Default route table propagation* and *Auto accept shared attachments*.
2. **Transit gateway attachments** → *Create* one VPC attachment each for claims, rival_quotes, dev and shared (both subnets). Not rival_policy: its range overlaps claims.
3. **Transit gateway route tables** → create `rt-prod`, `rt-dev`, `rt-shared`.
   - Associations: claims + rival_quotes → prod; dev → dev; shared → shared.
   - Propagations: prod ← claims, rival_quotes, shared · dev ← dev, shared · shared ← claims, rival_quotes, dev.
4. In each attached VPC's route table: route **10.32.0.0/11 → the Transit Gateway**.
5. **RAM** → *Create resource share* → resource type *Transit Gateways* → pick it → principals: your Organization or an account (optional). Leave *Allow external principals* off.

## 3. Test servers and the probe
EC2 → launch four `t4g.nano` Amazon Linux 2023 (arm64) instances, no public IP, IMDSv2 required:
- `rival_quotes-server`, `dev-server` in their VPCs: security group inbound **8080 from 10.40.0.0/16**.
- `rival_policy-server` in rival_policy: inbound **8080 from the prefix list `com.amazonaws.us-east-1.vpc-lattice`**.
- `claims-probe` in claims: outbound all.
User data for the servers: copy the `user_data` block in `terraform/servers.tf` (a python web server on 8080).

## 4. Prove the paths: Reachability Analyzer
VPC → **Reachability Analyzer** → *Create and analyze path*: source `claims-probe`, destination `rival_quotes-server`, port 8080 → *Reachable*. Repeat with `dev-server` → *Not reachable* (no route in rt-prod). To see the black hole: add a **static blackhole route** for 10.46.0.0/16 in rt-prod and analyze again; delete it afterwards.

## 5. VPC Lattice (lines 4 and 6)
1. VPC → **Lattice** → *Service networks* → *Create* `halcyon-trk102-group`, auth type **AWS IAM**. Auth policy: allow `vpc-lattice-svcs:Invoke` when `aws:PrincipalAccount` = your account.
2. *VPC associations*: add **claims** and **rival_policy** (both 10.40.0.0/16), each with a security group allowing 443 from its own VPC range.
3. *Target groups*: `policy` (Instances, VPC rival_policy, HTTP 8080, register `rival_policy-server`); three **Lambda** target groups for the tool functions (step 6).
4. *Services*: create `policy`, `policy-lookup`, `claim-history`, `authorise-payout`, each auth type **AWS IAM**, an **HTTPS 443** listener forwarding to its target group, and associated with the service network.
5. Service auth policies: `policy` allows the claims-app and agent roles; `claim-history` allows the agent role; `authorise-payout` allows the **agent role only, with condition `vpc-lattice-svcs:SourceVpc` = the claims VPC ID**.

## 6. The callers and the tool servers
Lambda → create from `app/caller.py` three times (Python 3.12, arm64), each with its **own role** (claims-app, agent, developer), in the claims VPC with a security group allowing 443 to the Lattice prefix list and 8080 to 10.32.0.0/11. Give each role `AWSLambdaVPCAccessExecutionRole` and an inline policy allowing `vpc-lattice-svcs:Invoke`. Set the environment variable `CALLER_ROLE`.
Create three functions from `app/mcp_tool.py` with `TOOL_NAME` = `policy_lookup`, `claim_history`, `authorise_payout` (no VPC needed), and add them to their Lattice target groups.
Test from the Lambda console: event `{"action":"call","url":"https://<payout service domain>/","sign":true,"method":"POST","body":{"jsonrpc":"2.0","id":1,"method":"tools/call"}}` → 200 for the agent, 403 for the developer.

## 7. Service Connect (line 5)
The services run in the **shared** VPC. Add two public subnets there (10.44.100.0/24 in AZ a, 10.44.101.0/24 in AZ b), an internet gateway and a route table with 0.0.0.0/0 → the internet gateway (Fargate pulls the images from the internet).
1. Cloud Map → *Create namespace* `claims.internal` (API calls only).
2. ECS → *Create cluster* (Fargate), default Service Connect namespace `claims.internal`.
3. Task definitions and services as in `terraform/ecs.tf`: `quotes-api` with Service Connect **client and server** (port name `http`, alias `quotes-api:8080`), and `quotes-caller` with Service Connect **client only**. Both in the shared VPC's public subnets with a public IP.
4. CloudWatch Logs → `/halcyon/trk102/ecs` → the caller's stream shows `quotes-api 200 ...`.

## 8. Cloud WAN (optional, lines 2 and 3, the stress test)
1. Network Manager → *Create global network* → *Create core network*, edge Regions us-east-1 and us-west-2 (add eu-west-1 for three).
2. Policy: segments **prod** (*Require attachment acceptance* on), **dev**, **shared**; segment action *share* shared with prod; attachment policy: association method **tag**, key `segment`. The JSON is `cloudwan_dryrun_policy` in the Terraform outputs (with dev added to the share).
3. Attach claims, dev and shared, plus a rival-west VPC (10.47.0.0/16) in us-west-2. Accept the prod attachments.
4. **Dry Run:** *Policy versions* → create a version that also shares shared with dev → view the change set → *Dry Run* → read the predicted routes: dev gains 10.44.0.0/16 (ADDED), prod has no changes. Don't execute it.
5. **Stress test:** delete dev's attachment and attach the dev VPC again with the tag `segment=prod` (the mistake) → it waits in *Pending attachment acceptance*. Don't accept it; prod never learns 10.45.0.0/16. Re-attach it with `segment=dev` afterwards.

## 9. Flow Monitor (line 7) and Ops Agent
1. Give the claims VPC a way out: a public subnet 10.40.100.0/24, an internet gateway, a NAT gateway, and 0.0.0.0/0 → NAT in the claims route table.
2. IAM → the probe's role → attach `CloudWatchNetworkFlowMonitorAgentPublishPolicy` (it already has `AmazonSSMManagedInstanceCore`).
3. CloudWatch → Network Monitoring → **Flow Monitor** → *Install agents* on `claims-probe` (Systems Manager installs the `AmazonCloudWatchNetworkFlowMonitorAgent` package).
4. *Create monitor*: local = the claims VPC, remote = the rival_quotes VPC. After 10-15 minutes, read the top flows and the network health indicator.
5. Ops Agent (preview): see the README section of the same name.

## 10. Clean up
Delete in reverse: Flow Monitor monitor → scope, NAT gateway → its Elastic IP (an unattached Elastic IP keeps billing); Cloud WAN attachments → core network → global network; ECS services → cluster → namespace; Lattice service associations → services → target groups → VPC associations → service network; Lambda functions; EC2 instances; Reachability paths; Transit Gateway attachments → Transit Gateway; RAM share; VPCs.
