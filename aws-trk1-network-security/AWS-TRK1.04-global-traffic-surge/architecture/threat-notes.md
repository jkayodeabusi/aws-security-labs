# Threat notes · AWS-TRK1.04

| Threat | Where | Control in the lab | Gap / next step |
|---|---|---|---|
| Forged DNS answers send customers to a fake upload page | api / app names | DNSSEC signs the zone (KMS key-signing key) | The DS record at the registrar completes the chain; monitor the `DNSSECInternalFailure` and `DNSSECKeySigningKeysNeedingAction` metrics |
| One insurer's traffic burns another insurer's AI budget | streaming API | API key per insurer; usage plan throttle; token ledger with conditional writes; 429 **before** the model call | Monthly reset job; alarms on remaining allowance |
| Retries double-charge tokens | streaming API | `Idempotency-Key` header; a conditional put rejects the duplicate (409) | Expire idempotency records with a TTL |
| Direct access to the web bucket | S3 web origin | Block Public Access; bucket policy allows only this CloudFront distribution (origin access control) | — |
| Uploaded photos kept forever | photos bucket | 30-day lifecycle rule on `photos/` | Object Lock for evidence photos if a regulator requires it |
| The AI triage decides a payout | Rekognition triage | Results are labels plus "send to an adjuster"; severity isn't assessed without Custom Labels | Human sign-off above a threshold |
| The AI blames the wrong side | incident summary | Code applies the rule table to measured metrics; the model only explains the verdict and cites field names | — |
| A dead Region keeps getting partner traffic | Global Accelerator | Endpoint health from the ALB's target health | Traffic dials for a planned drain |
| No HTTPS on the ALB | lab only | The lab has no domain, so the ALB listens on HTTP 80 | Production: an ACM certificate and an HTTPS listener (console guide) |
