# Architecture · AWS-TRK1.03

```mermaid
flowchart LR
  subgraph dc["Simulated data centre · VPC 172.16.0.0/16 (internet line = IGW)"]
    router["Router 172.16.1.10<br/>strongSwan · FRR AS 65010 · dnsmasq<br/>archive :8080"]
  end
  subgraph aws["us-east-1"]
    vpn["Site-to-Site VPN<br/>tunnel 1 (preferred) · tunnel 2 (AS path +3)"]
    dxgw["Direct Connect gateway<br/>(no VIF: configuration only)"]
    tgw{{"Transit gateway AS 64520"}}
    subgraph claims["Claims VPC 10.40.0.0/16 · private"]
      reader["Claims reader (Lambda)"]
      sync["Archive sync (Lambda)"]
      out["Resolver outbound<br/>rule: halcyon.internal → 172.16.1.10"]
      inb["Resolver inbound<br/>10.40.10.53 · 10.40.11.53"]
      phz[("Private zone<br/>aws.halcyon.internal")]
    end
    subgraph dev["Dev VPC 10.45.0.0/16 · no route to the data centre"]
      check["DNS check (Lambda)"]
    end
    prof["Route 53 Profile<br/>rule + zone · RAM share"]
    logs[("CloudWatch Logs<br/>tunnel logs · query logs")]
    s3[("S3 archive copy")] --> kb["Bedrock Knowledge Base (gated)"]
  end
  router <== "IPsec + BGP over the internet" ==> vpn --> tgw
  dxgw -. association .-> tgw
  tgw --> reader
  out -- "DNS over the VPN" --> router
  router -- "aws.halcyon.internal" --> inb
  prof -.-> check
  sync --> s3
  vpn --> logs
  out --> logs
```

**Why the data centre is a VPC.** It's the cheapest way to have a real IPsec peer. It is never connected to AWS by peering or the transit gateway: its only way to the claims VPC is the Site-to-Site VPN, exactly like a real data centre.

**Addresses:** claims 10.40.0.0/16 and dev 10.45.0.0/16 follow the [Halcyon address plan](../../world/halcyon-mutual.md); the data centre is 172.16.0.0/16; tunnel inside ranges 169.254.21.0/30 and 169.254.22.0/30.

The interactive [solution report](https://jkayodeabusi.github.io/aws-security-labs/aws-trk1-network-security/AWS-TRK1.03-hybrid-failover/architecture/solution-report.html) draws the same thing with the official AWS icons.
