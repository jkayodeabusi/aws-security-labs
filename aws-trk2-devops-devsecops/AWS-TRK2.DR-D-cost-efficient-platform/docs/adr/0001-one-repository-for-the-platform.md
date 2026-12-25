# ADR 1: One repository for the platform, one for each service

**Status:** accepted 2026-12-25

**Question.** One big repository for everything (monorepo), or one per service (polyrepo)?

**Decision.** The golden path module, the guard rules and the cost model live in **one platform repository**. Each service has its own repository, and it uses a **released version** of the module.

| | One for everything | One for each service |
|---|---|---|
| Change a rule everywhere | one pull request | a new version, and every team has to take it |
| Who can change what | needs code owners for each folder | the repository is the border |
| Build minutes | needs "build only what changed" from day one | only its own |
| A mistake reaches | everybody | one service |

**Why.** The bill is decided in the module: tags, budgets, hours, log limits. That has to change in one place. The services belong to teams who release on their own.

**What we accept.** Old versions of the module stay around. The platform team checks every month which services are behind.

**We'd change our mind if** two or three teams changed the same services every week.
