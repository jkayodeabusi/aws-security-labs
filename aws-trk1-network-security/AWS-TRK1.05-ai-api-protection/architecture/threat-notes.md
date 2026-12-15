# Threat notes · AWS-TRK1.05

| # | Threat | Control in this lab | Exhibit | Residual risk |
|---|---|---|---|---|
| T1 | Stolen API key used for a token flood (denial of wallet) | WAF rate limit per API key + per IP at CloudFront | A | A slow, distributed flood under the limits. Use the spend alarm (T4). |
| T2 | Scrapers and probes (Log4j-style headers, bad inputs) | Bot Control Common, KnownBadInputs, Core rule set | A, E | Bots that look like SDKs. They're counted, not blocked; the campaign report surfaces them. |
| T3 | Side door: calling the execute-api URL directly, skipping CloudFront | Regional web ACL allows only requests carrying the secret origin header | C | The header is a shared secret. Rotate it; consider a private API with CloudFront VPC origins. |
| T4 | Spend climbs anyway | Spend alarm on the estimated-cost metric → breaker throttles the usage plan to a floor | D | The estimate is only as good as the price you set in code. Reconcile with the bill. |
| T5 | Notebook uploads data to an unapproved host | Network Firewall domain allow-list, default drop | G | Approved services that can themselves store data (S3 in another account). Add VPC endpoint policies. |
| T6 | Notebook connects straight to an IP | No SNI/Host match → dropped by the strict-order default | G | — |
| T7 | DNS exfiltration / resolving attacker domains | DNS Firewall: allow list, then block `*` with NXDOMAIN; query logs | H | Hard-coded IPs (T6 covers those). |
| T8 | Someone adds a shortcut to the internet | Network Access Analyzer scope: any path from the notebook to an IGW that skips the firewall | I | Analyzer runs on demand here. Schedule it, or alert on route-table changes. |
| T9 | The AI teammate blocks the wrong thing | Its report only *proposes* rules; a human approves. Every claim cites a campaign and a request ID | E | A confident, wrong summary. That's why the code groups the records and the model only explains them. |
