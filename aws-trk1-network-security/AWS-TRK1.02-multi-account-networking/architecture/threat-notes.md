# AWS-TRK1.02: threat notes

| Threat | Where | Control in this lab | Evidence |
|---|---|---|---|
| A compromised dev workload reaches prod | backbone | Segments: dev's route table (or Cloud WAN segment) has no prod routes | verify: claims → dev NO_CONNECTION; RA path not found |
| A mis-tagged VPC joins prod | Cloud WAN onboarding | prod segment requires attachment acceptance | verify (stress): PENDING_ATTACHMENT_ACCEPTANCE |
| Someone attaches to the shared hub from another account | Transit Gateway | auto-accept shared attachments off; RAM share to named principals | RAM share status; attachment requests visible |
| A routing change silently cuts or opens a path | Cloud WAN policy | change set + Dry Run before execution | `verify.sh dryrun` |
| Anonymous or cross-account call to an internal service | VPC Lattice | network auth policy: signed requests from this account only | unsigned → 403 |
| A developer (or a stolen developer credential) authorises a payout | MCP tool | payout service policy: agent role only, from the claims VPC | developer → 403 |
| Traffic black-holed by a stale route | Transit Gateway | Reachability Analyzer names the route; static routes reviewed | break-it run |

## AI-specific
- **The agent's reach is a network decision.** Which tools the agent may call is in Lattice auth policies, in one place, not in the agent's prompt.
- **Least privilege per tool:** the read-only tools (lookup, history) and the money-moving tool (payout) have different policies. Add a guardrail or human approval for payouts above a limit; that's an application control, not covered here.
- **The AI teammate proposes, a deterministic tool confirms:** an Ops Agent finding is checked against Reachability Analyzer before anyone acts on it.

## Not covered (honest limits)
- Plain IP traffic between the two 10.40.0.0/16 VPCs: needs re-addressing.
- Inspection between segments (Network Firewall) is a later episode.
- The tool servers are MCP-shaped JSON-RPC stand-ins, not full MCP servers.
