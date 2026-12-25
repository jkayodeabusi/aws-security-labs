# ADR 5: Two zones, two models, one saved sentence

**Status:** accepted 2026-12-25

**Question.** What does the customer see when a part breaks?

**Decision.** Three steps down, each worse than the one before, and none of them an error page:
1. **A task dies:** the second one, in another zone, keeps answering.
2. **A model doesn't answer:** the other model in the same task does.
3. **Neither does, or the safety check is down:** a saved sentence. "Your claim is safe, and an adjuster will call you today."

**Why.** An insurance customer who writes at night has had a bad day. "Error 503" is the wrong answer, even when it's true.

**What we accept.** Two tasks cost twice as much as one, also at 4 in the morning. And one Region is still one Region: what to do when it's gone is AWS-TRK2.09.

**We'd change our mind if** the traffic were so small that a cold start is fine. Then one task and a clear message is honest and cheaper.
