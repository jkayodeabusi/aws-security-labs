# ADR 2: The safety check sits outside the model

**Status:** accepted 2026-12-25

**Question.** Do we tell the model to behave, or do we check it?

**Decision.** We check. Amazon Bedrock Guardrails looks at every question **before** a model sees it, and at every answer **before** the customer does. If the check doesn't answer, the customer gets the saved answer. **Closed, not open.**

**Why.** In our attack test, the version with rules in its prompt gave something away in **7 of 12** tries: a phone number, the customer list, the internal note. The checked version: **0 of 12**. A rule in a prompt is a request. `ApplyGuardrail` also works for any model, so the check stays when the model changes.

**What we accept.**
- It costs more than the model does: $0.55 for 1,000 questions, where the model's own words cost $0.14.
- It isn't a judge of truth. The grounding check let some wrong answers through (see ADR 4).

**The second half of this decision:** the full version never puts the internal note or other customers into the prompt. What the model doesn't know, it can't give away. The guardrail is the second line, not the first.

**We'd change our mind if** the check's delay became the slowest step. Today it runs beside the search, so it's hidden behind it.
