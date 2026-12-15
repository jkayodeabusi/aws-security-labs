# AWS-TRK1.02 · Connecting AWS Accounts and Regions Securely: architecture

```mermaid
flowchart LR
  subgraph home["us-east-1 (Halcyon home)"]
    subgraph claims["claims 10.40.0.0/16 · prod"]
      probe[claims probe EC2]
      callers[Lambda callers<br/>claims-app · agent · developer]
    end
    subgraph rpol["rival_policy 10.40.0.0/16 · prod (SAME RANGE)"]
      polsrv[policy server :8080]
    end
    subgraph rq["rival_quotes 10.46.0.0/16 · prod"]
      qsrv[quotes server :8080]
    end
    subgraph dev["dev 10.45.0.0/16 · dev"]
      dsrv[dev server :8080]
    end
    subgraph shared["shared 10.44.0.0/16 · shared"]
      ecs[ECS Service Connect · Fargate<br/>quotes-caller → quotes-api<br/>Cloud Map claims.internal]
    end
    tgw{{Transit Gateway<br/>rt-prod · rt-dev · rt-shared<br/>shared via RAM}}
    lat[[VPC Lattice service network<br/>auth policy: this account only]]
    tools[MCP tool servers<br/>policy-lookup · claim-history · authorise-payout]
  end
  subgraph west["us-west-2 (option)"]
    rwest["rival_west 10.47.0.0/16 · prod"]
  end
  cwan(("Cloud WAN core network<br/>segments prod · dev · shared<br/>(option)"))
  fm[/Network Flow Monitor<br/>claims → rival_quotes (option)/]

  probe -- 8080 --> tgw
  callers -- 8080 --> tgw
  tgw -- rt-prod --> qsrv
  tgw -. no route in rt-prod .-x dsrv
  tgw --- shared
  callers -- HTTPS, SigV4 --> lat
  lat --> polsrv
  lat --> tools
  claims --- cwan
  dev --- cwan
  shared --- cwan
  rwest --- cwan
  probe -. agent reports .-> fm
```

Stress test (option): dev's Cloud WAN attachment re-tagged `segment=prod` waits in *Pending attachment acceptance* and never joins prod.

## Trust boundaries
- **Segments (network):** prod and dev never share routes, on the Transit Gateway (route tables) or Cloud WAN (segments). Shared services reach both.
- **Identity (app layer):** every Lattice call is signed with SigV4 and checked twice: the service network policy (this account only) and the service policy (named roles). The payout tool also checks the source VPC.
- **Change control:** on Cloud WAN, prod attachments require acceptance, so a wrong tag creates a pending request, not a route.

## Data plane vs control plane
- Data plane: VPC → Transit Gateway / core network → VPC (IP), and VPC → Lattice (169.254.171.0/24) → target (by name).
- Control plane: Transit Gateway route tables, the Cloud WAN policy document, Lattice auth policies, RAM shares. These are what the verify script checks and what the episode's exhibits show.

## Why the overlap needs Lattice
claims and rival_policy are both 10.40.0.0/16. No IP route can tell them apart, so rival_policy isn't on the Transit Gateway at all. Lattice carries the calls by service name, so the ranges never meet. Anything that needs plain IP between them (a database replica, an app that can't sign requests) still needs one side re-addressed from the IPAM plan.
