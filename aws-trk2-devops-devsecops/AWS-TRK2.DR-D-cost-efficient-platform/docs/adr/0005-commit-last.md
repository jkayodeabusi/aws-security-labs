# ADR 5: Clean up first, commit last

**Status:** accepted 2026-12-25, to be reviewed after 60 days

**Question.** A one-year Savings Plan takes 12% to 28% off. Should we buy one now?

| One year, nothing upfront | Off the on-demand price |
|---|---|
| Lambda on Arm | 12% |
| Fargate on Arm | 21% |
| t3.medium servers | 28% |
| ml.c5.xlarge endpoint | 28% |

**Decision.** Not now. If we committed today, we'd promise to keep paying for the waste we're about to remove. The redesign takes 82% off. A Savings Plan on what's left would save around $60 a month, at most.

**When.** After 60 days of the new platform, look at the hours with the **lowest** use. Commit to that floor, not to the average.

**What AWS says.** For our test account, the Savings Plans recommendation is empty: there isn't enough steady use.
