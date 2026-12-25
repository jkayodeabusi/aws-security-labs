# ADR 3: Three environments, and only production is awake at night

**Status:** accepted 2026-12-25

**Decision.**

| | Production | Test | Dev |
|---|---|---|---|
| Hours | always | weekdays 7 to 19 | weekdays 7 to 19 |
| Capacity | Fargate | Fargate Spot | Fargate Spot |
| Logs kept | 30 days | 3 days | 3 days |
| Network way out | two NAT gateways | one, shared | one, shared |
| AI model endpoint | when needed | only during an evaluation | none |

**Why.** 60 of a week's 168 hours are office hours. Everything else is paying for an empty room: 64%.

**What we accept.** AWS can take a Spot task back with a [two-minute warning](https://docs.aws.amazon.com/AmazonECS/latest/developerguide/fargate-capacity-providers.html). That's fine in dev, and not for a claim that's being paid. Somebody who works late has to wake the service first.

**Separate accounts** for production and the rest stay as they are. They cost nothing extra, and they're the clearest line on the bill.
