# Architecture · AWS-TRK2.09

```mermaid
flowchart LR
  c(["Customers"]) --> dns["Route 53<br/>claims.halcyon.test"]
  subgraph east["us-east-1 · the main Region"]
    alb1["Load balancer"] --> s1["3 servers in 3 zones"]
    db1[("DynamoDB<br/>global table")]
    old["The old server<br/>gate: enable_drs"]
    a1[("Aurora writer<br/>gate: enable_aurora_global")]
  end
  subgraph west["us-west-2 · the standby"]
    alb2["Load balancer"] --> s2["1 server, grows to 3"]
    db2[("the copy")]
    drs["Elastic Disaster Recovery"]
    a2[("Aurora copy")]
  end
  dns -- "today" --> alb1
  dns -. "after ④" .-> alb2
  s1 --> db1
  s2 --> db2
  db1 -- "③ every claim, about a second" --> db2
  a1 --> a2
  old -- "its disk, all the time" --> drs
  fis["① Fault Injection Service"] -. "breaks a zone, a Region or the copy" .-> s1
  zs["② Zonal shift"] -. "leaves one zone" .-> alb1
  plan["④ ARC Region switch<br/>grow, then move"] --> s2
  plan --> dns
  hub["Resilience Hub"] -. "compares the design with what's signed" .-> plan
```

The recovery plan runs **from the standby Region**. The Region that's broken doesn't have to help.
