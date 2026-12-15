# Console click-through · AWS-TRK1.04

Builds the same lab by hand (us-east-1 for Region A and everything global, us-west-2 for Region B). Clean up with section 9.

> **Before you start:** open **Service Quotas → AWS Lambda → Concurrent executions** in both Regions. The test account had a limit of 10, and the surge test turned two-thirds of its requests into 502s (exhibit J). Request an increase if yours is low, and check your Bedrock tokens-per-day quota too.

## 1. One Region's app
1. **VPC → Create VPC → VPC and more:** `hailwatch-a`, `10.80.0.0/16`, 2 AZs, 2 public subnets, no private subnets, no NAT.
2. **Lambda → Create function:** `hailwatch-a-app`, Python 3.13, arm64, code from [app/app.py](app/app.py).
3. **EC2 → Target groups → Create:** type **Lambda function**, health check path `/health`, then register the function.
4. **Load balancers → Create → Application Load Balancer:** internet-facing, both public subnets, listener HTTP 80 → the target group.
5. **Create → Network Load Balancer:** internet-facing, both subnets, cross-zone on. Listener TCP 80 → a new target group of type **Application Load Balancer** that points at the ALB.
6. **API Gateway → Create API → REST API (Regional):** resource `/v1/health`, GET → Lambda proxy to the app. Deploy to a stage `prod`.

## 2. The streaming AI API with quotas
1. **DynamoDB → Create table:** `hailwatch-ledger`, partition key `pk` (String), on-demand. Add items such as `pk = insurer#insurer-c`, `allowance = 1200`, `remaining = 1200`.
2. **Lambda → Create function:** `hailwatch-a-analyze`, **Node.js 22.x** (response streaming needs a Node.js managed runtime), code from [app/analyze/index.mjs](app/analyze/index.mjs). Environment: `LEDGER_TABLE`, `MODEL_ID`, `INSURER_KEYS` (API key ID → insurer name, JSON).
3. **API Gateway:** add `/v1/claims/analyze`, POST, **API key required**. Integration: Lambda proxy. Under **Integration request → Response transfer mode**, choose **Stream**. Deploy.
4. **API keys → Create** one per insurer. **Usage plans → Create:** rate 20, burst 40, add the stage, and add the keys.
5. **Test:** `curl -N -X POST <invoke-url>/v1/claims/analyze -H "x-api-key: <key>" -d '{"claim_id":"HW-1"}'`. The answer arrives word by word. Repeat with insurer-c's key until you get **429**.

## 3. Region B and the ledger replica
Repeat sections 1–2 in **us-west-2** with `10.81.0.0/16`. Use the **same API key values** in both Regions, so clients don't notice a failover. Then **DynamoDB → the table → Global tables → Create replica** in us-west-2.

## 4. Route 53: latency, health checks, DNSSEC
1. **Route 53 → Hosted zones → Create:** public, `hailwatch-lab.example` (or a domain you own).
2. **Health checks → Create** one per Region: endpoint by domain name `<api-id>.execute-api.<region>.amazonaws.com`, HTTPS, path `/prod/v1/health`, fast interval (10 s), failure threshold 2.
3. **Create record** `api` (CNAME, TTL 30), **Latency** routing, two records: one per Region, each with its health check.
4. **DNSSEC signing → Enable:** create a KMS key (ECC_NIST_P256, sign and verify) in **us-east-1** when asked. Route 53 shows the **DS record** to add at your registrar. Without a registered domain, stop here and query the zone's own name servers (`scripts/dnsq.py`).

## 5. CloudFront for the web app
1. **S3 → Create bucket** (Block Public Access on), upload [app/web/index.html](app/web/index.html).
2. **CloudFront → Create distribution:** origin = the bucket, **Origin access control** (create new), and let CloudFront update the bucket policy. Cache policy *CachingOptimized*, viewer protocol *Redirect HTTP to HTTPS*, default root object `index.html`.
3. With a domain: request an **ACM** certificate in us-east-1 (DNS validation), add it and the alternate domain name, then an alias `app` record in Route 53.

## 6. Global Accelerator for partners
**Global Accelerator → Create accelerator:** listener TCP 80, endpoint groups us-east-1 and us-west-2, each with that Region's ALB (client IP preservation on). Note the two static IPs, then add an alias `partners` record.

## 7. Photo triage
1. **S3 → Create bucket** `hailwatch-photos-…`, add a lifecycle rule to expire `photos/` after 30 days.
2. **Lambda** `hailwatch-triage`, Python, code from [app/triage.py](app/triage.py). The role needs `rekognition:DetectLabels`, read on `photos/*` and write on `triage/*`.
3. **Bucket → Properties → Event notifications:** All object create events, prefix `photos/`, destination the function.
4. **Custom Labels (optional, billed per hour while running):** Rekognition → Custom Labels → create a project, label hail photos by severity, train, **start** the model, test, then **stop** it.

## 8. Is it us or the internet?
1. **CloudWatch → Network Monitoring → Internet Monitor → Create monitor:** resource = the CloudFront distribution, 100% of traffic.
2. **Network Monitoring → Synthetic monitors → Create:** source = a Region A subnet, destination = the partner's **private** address (in the lab, the private IP of Region A's NLB stands in for the partner's gateway), TCP 80. Probes run from private interfaces in your subnet, so they can't reach a public IP without a NAT path: they're for private partner links (VPN, Direct Connect).
3. Run `scripts/verify.sh diagnose slow` after setting the app's `SLOW_MS` to 2500, and `scripts/verify.sh diagnose partner` after pointing the probe at an address that doesn't answer.

## 9. Clean up
Global Accelerator (disable, then delete) → CloudFront (disable, then delete) → Route 53 (disable DNSSEC signing, deactivate and delete the key-signing key, delete records and health checks, delete the zone) → schedule the KMS key for deletion → monitors → API Gateway APIs, usage plans and keys → load balancers and target groups → Lambda functions → DynamoDB table (replica first) → S3 buckets → VPCs, in both Regions.
