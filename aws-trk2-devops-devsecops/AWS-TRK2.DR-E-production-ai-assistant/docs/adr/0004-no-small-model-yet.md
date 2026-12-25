# ADR 4: No small model, for now

**Status:** accepted 2026-12-25. We proposed the opposite, and the benchmark said no.

**Question.** Should easy questions go to a smaller, cheaper model?

**Decision.** Not yet. The large model answers everything the cache can't. The switch (`routing`) stays in the code, and it's **off**.

**Why.** We measured both ways, with the same 40 questions:

| | One prompt for everything (the demo) | Full, with routing | Full, without routing |
|---|---|---|---|
| Right answers | 36 of 40 | **31 of 40** | 36 of 40 |
| Typical answer | 7.7 s | 1.3 s | 1.1 s |
| Slow answer (95%) | 8.6 s | 4.8 s | 4.5 s |
| Model cost, 1,000 questions | $1.01 | $0.04 | $0.14 |

Routing would save ten cents for every 1,000 questions, and pay for it with five more wrong answers in 40. It wasn't even faster, because the cache had already taken the easy half.

**What the small model got wrong matters more than how often.** It told a customer that river flood is covered. The policy says it isn't. The grounding check let that sentence through: the words were close to the text, and only the "not" was missing.

**What we accept.** A higher model bill than we could have.

**We'd change our mind if** a small model reached 36 of 40 on our own questions. A model's general score isn't an argument here.
