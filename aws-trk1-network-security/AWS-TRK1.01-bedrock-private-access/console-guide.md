# AWS-TRK1.01 · Securing an AWS Bedrock AI Workload Without Public Internet: console click-through

This builds the same end state as the Terraform, by hand. Console labels shift now and then. If a button is named slightly differently, look for the same idea nearby. Use one region throughout, the same `region` as the Terraform. Names below use the prefix `halcyon-trk101`.

> Prefer the Terraform for the real lab, and use this guide to *see* where every setting lives. If you build both, use different regions or accounts so the names don't collide.

## 0. Model access
**Bedrock console → Model access** (or **Model catalog**). Make sure **Titan Text Embeddings V2** and your generation model (default **Amazon Nova Lite**) are available in this region. Some providers ask for a one-time use-case form.

## 1. Address plan with IPAM
1. **VPC console → IPAM → Create IPAM**. Tier: **Advanced** (the Free tier can't create pools in the private scope; Advanced costs $0.00027 per active IP-hour). Operating regions: your region.
2. Open the IPAM's **private scope → Create pool**. Address family IPv4, locale = your region. Provision CIDR `10.40.0.0/14`. Allocation netmask: default /16, min /16, max /24.
3. *Why it matters:* every VPC Halcyon creates from now on takes its range from this pool, so no two VPCs overlap by accident. That pays off in AWS-TRK1.02.

## 2. The VPC: dual-stack, no internet
1. **VPC console → Your VPCs → Create VPC → VPC only**.
   - IPv4 CIDR: **IPAM-allocated CIDR block**, pick the pool, netmask /16.
   - IPv6: **Amazon-provided IPv6 CIDR block**.
2. After creation: **Actions → Edit VPC settings** → tick **Enable DNS resolution** and **Enable DNS hostnames**. Private DNS for endpoints needs both.
3. **Subnets → Create subnet** four times: two **app** subnets (`x.x.0.0/24`, `x.x.1.0/24`) and two **endpoints** subnets (`x.x.10.0/24`, `x.x.11.0/24`), one of each per AZ. Give each an IPv6 /64.
4. **Route tables:** create `app-rt` and `endpoints-rt` and associate the matching subnets. **Add no routes.** Each table shows only the `local` routes. *Point at this on camera: there is no 0.0.0.0/0.*
5. **Do not** create an internet gateway or a NAT gateway.

## 3. Security groups and the NACL
1. **Security groups → Create**: `halcyon-trk101-app` and `halcyon-trk101-endpoints`. **Delete the default outbound rule** on `app`.
2. `app` outbound: **HTTPS 443 → destination `halcyon-trk101-endpoints`**, and **HTTPS 443 → prefix list `com.amazonaws.<region>.s3`** (the list appears after step 4.1).
3. `endpoints` inbound: **HTTPS 443 from `halcyon-trk101-app`**.
4. **Network ACLs → Create** `halcyon-trk101-app-nacl` and associate it with the app subnets. Copy the rules from `terraform/network.tf` (`nacl_rules`): outbound 443 anywhere, 80 and 1024–65535 inside the VPC, UDP 4789 inside the VPC; inbound 1024–65535 anywhere, 80 and UDP 4789 inside the VPC.
   *Teaching point:* the NACL allows 443 out to anywhere, yet nothing reaches the internet, because nothing routes there.

## 4. The doors: endpoints and their policies
1. **Endpoints → Create endpoint → AWS services** → `com.amazonaws.<region>.s3`, type **Gateway** → route table `app-rt` → **Policy: Custom**. Paste the `HalcyonClaimsBucketOnly` statement from `terraform/endpoints.tf` with your bucket name (create the bucket in step 6.1 first, or come back to this).
2. **Create endpoint** → `com.amazonaws.<region>.bedrock-agent-runtime`, type **Interface** → VPC → subnets: the two **endpoints** subnets → security group `endpoints` → **Enable DNS name: on** → **Policy: Custom** (paste `agent_runtime_policy` from `endpoints.tf` once the Knowledge Base exists; use **Full access** until then).
3. Repeat for `com.amazonaws.<region>.bedrock-runtime`.
4. Open an endpoint → **Subnets** tab. Note the private IP in each AZ: the assistant will resolve Bedrock's public name to these.

## 5. See everything: Flow Logs
1. **CloudWatch → Log groups → Create** `/halcyon/trk101/vpc-flow-logs`, retention 7 days.
2. **VPC → select the VPC → Flow logs → Create flow log**. Filter **All**, aggregation **1 minute**, destination **CloudWatch Logs**, the log group above, and an IAM role (the console can create one). **Log record format: Custom.** Add `flow-direction`, `traffic-path`, `pkt-srcaddr` and `pkt-dstaddr` to the defaults.

## 6. The brain: documents, vectors, Knowledge Base
1. **S3 → Create bucket** `halcyon-trk101-claims-docs-<random>`: Block Public Access on, versioning on. Upload the four files from `data/claims-docs/` into a `claims-docs/` folder.
2. **S3 → Vector buckets → Create vector bucket** `halcyon-trk101-vectors-<random>`. Inside it, **Create vector index** `claims-index`: dimension **1024**, distance **Cosine**. Under non-filterable metadata keys, add `AMAZON_BEDROCK_TEXT` and `AMAZON_BEDROCK_METADATA`.
3. **Bedrock → Knowledge Bases → Create → Knowledge Base with vector store.** Data source: **S3**, the bucket, prefix `claims-docs/`. Embeddings: **Titan Text Embeddings V2**, 1024. Vector store: **S3 Vectors**, choose the existing bucket and index (or let the console quick-create them). Let it create the service role.
4. Open the Knowledge Base → data source → **Sync**. Wait for *Complete*. Use **Test knowledge base** on the right to ask: *"What do we need before paying a hail claim over 25,000 dollars?"*

## 7. The assistant inside the VPC
1. **Lambda → Create function** `halcyon-trk101-claims-assistant`, Python 3.13. Paste `app/claims_assistant.py`. Set the handler to `claims_assistant.handler`, timeout to 30 s.
2. **Configuration → Environment variables:** `KB_ID`, `MODEL_ARN` (the model ARN, see `outputs.tf` → `generation_model_arn`), `CLAIMS_BUCKET`.
3. **Configuration → VPC:** the VPC, the two **app** subnets, security group **app**, and tick **Allow IPv6 traffic for dual-stack subnets**.
4. **Permissions:** add the statements from `aws_iam_role_policy.assistant` in `app.tf`, plus the managed policy `AWSLambdaVPCAccessExecutionRole`.
5. **Test** with these events:
   - `{"action":"dns"}`: Bedrock resolves to the private IPs from step 4.4.
   - `{"action":"egress_test"}`: `BLOCKED`.
   - `{"action":"ask","question":"What do we need before paying a hail claim over 25,000 dollars?"}`: an answer, with `claims-docs/hail-claims-sop.md` as a source.

## 8. Prove the paths: Reachability Analyzer
1. **VPC → Reachability Analyzer → Create and analyze path.** Source: a network interface in an app subnet with the `app` security group (create one under **EC2 → Network interfaces**, which is free). Destination: the **bedrock-agent-runtime VPC endpoint**, protocol TCP, port 443. Result: **Reachable**, with every hop listed.
2. Create a second path: same source, destination IP `1.1.1.1`, port 443. Result: **Not reachable**. Read the explanation; it names the component that stops the packet.

## 9. Optional pieces
- **VPC Block Public Access:** **VPC → Settings → Block public access → Edit** → bidirectional. ⚠️ This applies to **every VPC in the region in this account**.
- **Bedrock invocation logging:** **Bedrock → Settings → Model invocation logging**. ⚠️ Region-wide, and the logs contain prompt text.
- **Traffic Mirroring:** **VPC → Traffic mirroring**: create a target (the sensor's ENI), a filter (accept TCP both ways) and a session (source = worker ENI). On the sensor, open **Session Manager** and run `sudo tcpdump -nn -i any udp port 4789`. You see who talked to whom, not what they said.
- **Partner PrivateLink:** **VPC → Endpoint services → Create**: choose the internal NLB (target: the ALB, which targets the Lambda). In a second VPC with the **same CIDR**, **Endpoints → Create → Endpoint services that use NLBs and GWLBs** → paste the service name.

## 10. Clean up
Delete in reverse order: the Lambda (its ENIs take a while to release), the Knowledge Base, the vector index and bucket, the S3 bucket, the endpoints, the flow log, the VPC, then the IPAM pool and IPAM.
