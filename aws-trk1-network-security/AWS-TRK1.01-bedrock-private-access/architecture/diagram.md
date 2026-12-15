# AWS-TRK1.01 · Securing an AWS Bedrock AI Workload Without Public Internet: architecture

```mermaid
flowchart LR
  subgraph ACCT["Halcyon AWS account · region"]
    subgraph VPC["Claims VPC · IPv4 from IPAM pool + IPv6 /56 · NO internet gateway · NO NAT"]
      subgraph APP["App tier subnets (AZ a, AZ b) · NACL + SG 'app'"]
        L["Lambda: claims assistant"]
        P["Probe ENI (Reachability Analyzer)"]
      end
      subgraph EPT["Endpoint tier subnets · SG 'endpoints' (443 from app only)"]
        E1["Interface endpoint<br/>bedrock-agent-runtime<br/>policy: this KB + approved model"]
        E2["Interface endpoint<br/>bedrock-runtime<br/>policy: approved models"]
      end
      GW["Gateway endpoint: S3<br/>policy: claims bucket only"]
      FL[("VPC Flow Logs → CloudWatch Logs")]
    end
    KB["Bedrock Knowledge Base"]
    SV[("S3 Vectors index")]
    DOCS[("S3: claim documents<br/>bucket policy: assistant only via the VPC endpoint")]
    FM["Approved foundation model"]
  end
  NET(("Internet"))

  L -- "443 · private DNS" --> E1 --> KB
  KB --> SV
  KB -. "ingestion (service side)" .-> DOCS
  KB --> FM
  L -- "443 · prefix-list route" --> GW --> DOCS
  L -. "✗ no route · ✗ no SG rule" .-> NET
  P -. "Reachability Analyzer: path to E1 ✓ · path to 1.1.1.1 ✗" .-> E1
  VPC -.-> FL
```

## Trust boundaries
1. **App tier → endpoint tier.** Only TCP 443, enforced by security group reference: the `app` group's egress and the `endpoints` group's ingress.
2. **Endpoint → AWS service.** The endpoint policy limits *what* can pass: this Knowledge Base and the approved model ARNs, for principals in this account only.
3. **VPC → S3.** The gateway endpoint policy allows only the claims bucket. The bucket policy denies the assistant's role unless the request arrives through that endpoint (`aws:SourceVpce`).
4. **VPC → internet.** There is no path. The route table has no default route, the security group has no egress rule, and VPC Block Public Access is an optional guard across the whole region.

## Data plane vs control plane
- **Data plane, in the VPC:** the Lambda calls Retrieve and RetrieveAndGenerate, and reads from S3.
- **Control plane, outside the VPC:** Terraform, the ingestion job and the Knowledge Base's own reads of S3 run from your workstation or inside the Bedrock service. The Knowledge Base reads S3 with its own role, which is why the bucket policy restricts the *assistant's* role and not every principal.

## Optional parts
- **Partner PrivateLink:** NLB → ALB → Lambda, published as an endpoint service and consumed from a broker VPC with the **same CIDR**.
- **Traffic Mirroring:** a claims worker's ENI mirrored over VXLAN (UDP 4789) to a sensor. It shows the metadata, not the TLS content.
- **Before design (`legacy_open_egress`):** a public subnet, IGW, NAT and a default route. It works, but every packet has a way out.
