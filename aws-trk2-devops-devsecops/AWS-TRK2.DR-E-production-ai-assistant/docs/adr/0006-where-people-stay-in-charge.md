# ADR 6: Where people stay in charge

**Status:** accepted 2026-12-25

**Question.** AI helps in four places now: it writes code, it answers customers, it finds causes, it plans recovery tests. Where does a person decide?

| Where AI helps | AI may | A person decides |
|---|---|---|
| **Delivery** | review a change, write tests | what goes to production |
| **The assistant** | explain a policy | whether a claim is paid, and how much |
| **Operations** | read logs, find a cause, propose a repair | any repair that customers would notice |
| **Recovery** | draft the plan for a game day | when to leave a Region |

**The rule behind it.** AI may do what's easy to undo. A person decides what isn't.

**What we accept.** It's slower. In the zone test of AWS-TRK2.09, a person was the slowest step.

**We'd change our mind if** the same decision came out the same way every time for months. Then it isn't a decision any more, and it becomes a runbook.
