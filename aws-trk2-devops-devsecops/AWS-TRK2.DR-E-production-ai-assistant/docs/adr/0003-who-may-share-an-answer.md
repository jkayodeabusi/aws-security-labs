# ADR 3: A cached answer belongs to a policy, not to a question

**Status:** accepted 2026-12-25

**Question.** Two customers ask the same thing. May they get the same stored answer?

**Decision.** Only when their **policy terms are the same**: product, deductible and limit. The cache key is the question's meaning **and** those three, and the filter runs inside the search (`filter` on Amazon S3 Vectors), not after it.

**Why.** Half of the questions in our benchmark came out of the cache, in about 0.3 seconds, for no model cost. But "What is my deductible?" has a different right answer for each policy. With one shared cache, our home customer was told **500 dollars** instead of **1,000**. Fast, sure of itself, and wrong.

**The other setting:** how alike two questions must be. We measured pairs that mean the same (distance 0.009 to 0.109) and pairs that only look alike (never shared), and chose **0.15**.

**What we accept.** A smaller cache, because fewer people share. And a wrong answer that gets stored is wrong for everybody who asks later. In our last run two wrong answers became four that way. So nothing is stored unless it passed the output check, and a policy change must empty the cache.

**We'd change our mind if** answers held anything personal. Then nothing is shared at all.
