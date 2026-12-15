# ADR-001 · Direct Connect with a VPN backup, not two Direct Connects (yet)

**Status:** accepted for tonight · **Date:** 2026-12-14 (fictional scenario) · **Decider:** Head of Claims Operations, with networking

## Context
The claims archive is in Halcyon's data centre. One Direct Connect circuit carries about 2,000 archive reads an hour. The carrier will cut the fibre at 22:00 for repairs. A second Direct Connect needs a new cross-connect at a Direct Connect location, which takes weeks.

## Options
| Option | Resiliency (Resiliency Toolkit) | Time to have it | Failover | Cost shape |
|---|---|---|---|---|
| A · One Direct Connect | development and test only | in place | none | port-hours + data out |
| B · One Direct Connect + Site-to-Site VPN backup | better than one circuit, below 99.9% | hours | BGP: DX preferred for the same prefix; the VPN route takes over when DX withdraws | + about $0.05/hour VPN + a transit gateway attachment |
| C · Two Direct Connects, two locations | 99.9% (high) | weeks | BFD + BGP, sub-second detection | 2× port-hours |
| D · Four Direct Connects, two locations, separate devices | 99.99% (maximum) | weeks | BFD + BGP | 4× port-hours |

## Decision
**B tonight, C next quarter.** The VPN rides the data centre's internet line, so it survives the fibre cut. The transit gateway prefers Direct Connect for the same prefix, so the VPN carries nothing until Direct Connect withdraws.

## Rules we'll keep
1. **Advertise the same prefixes over the VPN and Direct Connect.** A more specific prefix on the VPN would pull traffic off Direct Connect, because the most specific route always wins first.
2. **Prepend the AS path on the backup tunnel**, so the choice between the two tunnels is deliberate.
3. **Measure the failover; don't quote it.** VPN failover waits for BGP's hold timer and dead-peer detection. In this lab's test it was measured (see exhibit H).
4. **Resolver endpoints sit in one shared VPC,** and every other VPC gets the rules through a Route 53 Profile.

## Consequences
- The VPN has lower bandwidth and an internet path: fine for archive reads, not for bulk copies.
- Two tunnels go to two AWS endpoints, so AWS maintenance on one endpoint doesn't take the backup down.
