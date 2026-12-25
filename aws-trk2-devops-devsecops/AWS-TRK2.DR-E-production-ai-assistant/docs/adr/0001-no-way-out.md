# ADR 1: The assistant has no way out

**Status:** accepted 2026-12-25

**Question.** The assistant reads text from strangers. What can it reach if somebody takes it over?

**Decision.** It runs in private subnets whose route table has **no route to the internet**. It reaches six AWS services through VPC endpoints, and the Bedrock door only leads to **our own guardrail**.

| | Public subnet | Private subnet + NAT gateway | Private subnet + endpoints |
|---|---|---|---|
| Can send data to any address | yes | yes | no |
| Costs while idle | nothing | the NAT gateway | five interface endpoints in two zones |
| Work to add a new AWS service | none | none | one more endpoint |

**Why.** A security group can be opened by mistake. A route that doesn't exist can't be used by mistake.

**What we accept.** The five interface endpoints in two zones add about $73 a month, busy or not. And private DNS counts for the **whole VPC**: when we switched it on, the demo beside it couldn't fetch its image any more, until we let it knock on the same doors.

**We'd change our mind if** the assistant needed a service on the internet. Then that one address goes through a proxy with an allowed list.
