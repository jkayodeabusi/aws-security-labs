# Console click-through · AWS-TRK1.05

This builds the same lab by hand in the AWS console (us-east-1). Terraform is faster; this guide shows where everything lives. Clean up with section 10 when you're done.

## 1. The inference API
1. **Lambda → Create function:** Python 3.13, arm64, name `obttivityai-inference`, code from [app/inference.py](app/inference.py). Env `MODEL_ID`, `METRIC_NAMESPACE=ObttivityAI`. Its role needs `bedrock:InvokeModel` and basic logging.
2. **API Gateway → REST API → New:** resource `/inference`, method POST, Lambda proxy integration, **API key required** on.
3. **Deploy API** to stage `prod`. **Usage plans → Create:** rate 50, burst 100; add the stage and two API keys (`customer-acme`, `customer-bot`).

## 2. Close the side door
1. Make up a long random secret (the *origin header value*).
2. **WAF & Shield → Web ACLs → Create** (Region us-east-1, resource type *Regional*), name `origin-check`, associate the API's `prod` stage.
3. One rule: **allow** if header `x-origin-verify` exactly matches the secret. **Default action: Block.**

## 3. The edge
1. **CloudFront → Create distribution:** origin = `<api-id>.execute-api.us-east-1.amazonaws.com`, origin path `/prod`, HTTPS only. Under **Add custom header**: `x-origin-verify` = the secret.
2. Behaviour: allow all methods, cache policy **CachingDisabled**, origin request policy **AllViewerExceptHostHeader** (so `x-api-key` reaches the API).
3. **WAF & Shield → Web ACLs → Create** (Global/CloudFront), name `obttivityai-edge`, associate the distribution. Rules in this order:
   - **Rate-based:** 100 requests per 5 minutes per IP → block.
   - **Rate-based with custom key:** header `x-api-key`, 150 per 5 minutes → block.
   - **AWS managed:** Known bad inputs, Core rule set.
   - **AWS managed: Bot Control, inspection level Common.** Edit the rule group and set `CategoryHttpLibrary`, `SignalNonBrowserUserAgent` and `SignalKnownBotDataCenter` to **Count**: your paying customers are SDKs running in data centres.
4. **Logging and metrics → Enable:** Firehose stream whose name starts with `aws-waf-logs-`, delivering to an S3 bucket.

## 4. The spend circuit breaker
1. **CloudWatch → Alarms → Create:** metric `ObttivityAI / EstimatedCostUSD` (Function = obttivityai-inference), statistic Sum, period 1 minute, threshold = your 5-minute budget ÷ 5, action → an SNS topic.
2. **Lambda → Create function** `obttivityai-breaker` from [app/breaker.py](app/breaker.py), env `USAGE_PLAN_ID`, `FLOOR_RPS=1`. Role: `apigateway:PATCH` and `apigateway:GET` on that usage plan only. **Subscribe** it to the SNS topic.

## 5. Door 2: the research VPC
1. **VPC → Create VPC (VPC only):** `obttivityai-research`, `10.61.0.0/16`, DNS hostnames on. **No internet gateway.**
2. Subnets `10.61.1.0/24` (notebook) and `10.61.0.0/28` (transit gateway), same AZ.
3. **EC2 → Launch** Amazon Linux 2023 arm64 `t4g.micro` in the notebook subnet, no public IP, instance profile with `AmazonSSMManagedInstanceCore` + `bedrock:InvokeModel`, IMDSv2 required.

## 6. The transit gateway and the inspection VPC
1. **Transit gateways → Create:** turn **off** default route table association and propagation.
2. **Create VPC** `obttivityai-inspection`, `10.60.0.0/16`, with three /28 subnets in the same AZ: `tgw` (10.60.0.0/28), `firewall` (10.60.0.16/28), `public` (10.60.0.32/28). Internet gateway attached; NAT gateway in `public`.
3. **Transit gateway attachments:** one for research (its TGW subnet), one for inspection (its TGW subnet) with **Appliance mode support: enable**.
4. **Transit gateway route tables:** `spokes` (research associated; `0.0.0.0/0 → inspection attachment`) and `inspection` (inspection associated; `10.61.0.0/16 → research attachment`).
5. Research route table: `0.0.0.0/0 → transit gateway`.

## 7. Network Firewall
1. **Network Firewall → Rule groups → Create:** stateful, **strict order**, *Domain list*: `bedrock-runtime.us-east-1.amazonaws.com`, `ssm.us-east-1.amazonaws.com`, `ssmmessages.us-east-1.amazonaws.com`, `ec2messages.us-east-1.amazonaws.com`; types **TLS SNI** and **HTTP Host**; action **Allow**. Under **Rule variables**, set **HOME_NET** to `10.60.0.0/16, 10.61.0.0/16`. Domain lists only inspect traffic *from* HOME_NET, and it defaults to the firewall's own VPC: leave it and every notebook flow falls through to the default drop (SSM included).
2. **Firewall policies → Create:** strict order, default actions **Drop established** + **Alert established**, add the rule group.
3. **Firewalls → Create:** inspection VPC, firewall subnet. **Logging:** Alert and Flow to CloudWatch log groups.
4. Routes in the inspection VPC:
   - `tgw` subnet: `0.0.0.0/0 → firewall endpoint (vpce-…)`
   - `firewall` subnet: `0.0.0.0/0 → NAT`, `10.61.0.0/16 → transit gateway`
   - `public` subnet: `0.0.0.0/0 → IGW`, `10.61.0.0/16 → firewall endpoint` (the return path goes back through the firewall)

## 8. DNS Firewall and the proof
1. **Route 53 → Resolver → DNS Firewall → Rule groups → Create:** rule 100 **Allow** a domain list of the four names above (with trailing dots); rule 200 **Block** domain list `*`, response **NXDOMAIN**. Associate with the research VPC.
2. **Resolver → Query logging:** log the research VPC to a CloudWatch log group.
3. **VPC → Network Access Analyzer → Create scope:** match paths **source** = the notebook's network interface, **destination** = resource type *Internet gateway*; **exclude** paths **through** the firewall endpoint. **Analyze:** "No findings" is the pass. Add an IGW + route to the research VPC and analyze again to see the finding (Terraform: `break_bypass = true`).

## 9. Central policy (look, don't buy)
- **Network Security Manager:** create a WAF rule (try *Generate with AI* from a sentence), a template, a policy with **remediation off**, a scope (CloudFront distributions tagged `Episode=AWS-TRK1.05`) and a deployment. Coverage shows which resources the policy would protect. It's billed per account-hour while policies exist: delete everything in the same hour (`scripts/nsm.py delete`).
- **Firewall Manager:** needs AWS Organizations, a delegated admin and AWS Config, and costs $100 per policy per Region per month. Open **Firewall Manager → Security policies → Create** to see the WAF policy options, then cancel.
- **Shield Advanced:** never subscribe in a lab: it's a $3,000/month, one-year commitment.

## 10. Clean up (same day)
Delete in this order: NSM deployment → policy → scope → template → rule; CloudFront distribution (disable, wait, delete); web ACLs; Network Firewall (and its policy and rule group); NAT gateway, then release its Elastic IP; transit gateway attachments, then the transit gateway; DNS Firewall association and rule group; the EC2 instances; both VPCs; API Gateway; Lambda functions; Firehose; the S3 bucket (empty it first); SNS; alarms; log groups.
