# ADR-001 · Route 53 for the API, Global Accelerator for partners, CloudFront for the web app

**Status:** accepted · **Date:** 2026-12-14 (fictional scenario) · **Decider:** COO, with the platform team

## Context
On a storm day HailWatch's traffic jumps about 40 times in two hours, from several countries. There are three kinds of traffic: customers and adjusters on the web app, insurers' claims systems calling the API, and a TCP claims feed from partner systems. One Region's endpoint may fail in the middle of it.

## Options per path
| Path | Option | Failover | Why / why not |
|---|---|---|---|
| Customer API | **Route 53 latency records + health checks** | when resolvers' cached answers expire (TTL 30 s here) | API Gateway can't sit behind Global Accelerator; DNS is the only global layer that fits |
| Customer API | Global Accelerator | — | not possible: its endpoints are ALB, NLB, EC2 and Elastic IPs |
| Partner systems | **Global Accelerator → ALB / NLB** | on endpoint health, without waiting for DNS | two static anycast IPs partners can allow-list; traffic enters the AWS network at the nearest edge |
| Partner systems | Route 53 only | after the TTL, and some clients ignore TTLs | partners pin IPs that change |
| Web app | **CloudFront** | origin failover groups if needed | the surge is mostly cacheable; the edge absorbs it |

## ALB or NLB?
- **ALB** (layer 7): HTTPS routing by path and host, Lambda targets. The reports service.
- **NLB** (layer 4): TCP, static IPs per AZ, preserves the connection. The partner claims feed. In the lab the NLB forwards to the ALB (an ALB-type target group), so both reach the same service.

## Consequences
- DNS failover is not instant. The record TTL is the floor, and the decision beat shows it next to Global Accelerator's.
- Global Accelerator adds $0.025 an hour plus a data-transfer premium. That's worth it only for the partner path.
- DNSSEC protects the answers. It needs the DS record at the registrar, and a KMS key in us-east-1.
