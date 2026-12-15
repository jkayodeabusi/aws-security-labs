# Architecture · AWS-TRK1.04

```mermaid
flowchart LR
  cust([Customers, adjusters]) --> r53["Route 53 zone (DNSSEC-signed)<br/>api: latency + health checks · app: alias"]
  cust --> cf["CloudFront → S3 web app (OAC)"]
  partners([Insurers' systems]) --> ga["Global Accelerator<br/>2 static anycast IPs (option)"]
  subgraph A["Region A · us-east-1 · 10.80.0.0/16"]
    apiA["API Gateway (REST)<br/>/v1/health · /v1/claims/analyze (STREAM)"]
    appA["Reports app (Lambda)"]
    anA["Analyze (Lambda, Node.js streaming)"]
    albA["ALB"] --> appA
    nlbA["NLB (TCP)"] --> albA
    photos[("S3 photos")] --> tri["Triage (Lambda)"] --> rek["Rekognition"]
  end
  subgraph B["Region B · us-west-2 · 10.81.0.0/16"]
    apiB["API Gateway"] ; appB["Reports app"] ; anB["Analyze"]
    albB["ALB"] --> appB
    nlbB["NLB (static IPs)"] --> albB
  end
  ddb[("DynamoDB global table<br/>token ledger")]
  br["Amazon Bedrock (or a labelled stand-in)"]
  r53 --> apiA & apiB
  ga --> albA & albB
  apiA --> appA & anA
  apiB --> appB & anB
  anA & anB --> ddb
  anA & anB --> br
  im["Internet Monitor (CloudFront)"] -.-> diag["diagnose: rule table + AI summary"]
  nsm["Network Synthetic Monitor<br/>Region A subnet → partner IP"] -.-> diag
```

Three separate paths: **DNS** picks the Region for the API, **CloudFront** serves the web app, **Global Accelerator** carries partner traffic to ALBs. The interactive [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.04-global-traffic-surge/architecture/solution-report.html) draws it with the official AWS icons.
