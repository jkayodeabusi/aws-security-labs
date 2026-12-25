# ADR 4: AI apps get a golden path too: small question, small model, own profile

**Status:** accepted 2026-12-25

**Decision.** Every AI feature follows four rules:

1. **Send what the question needs.** Pick the chapters first. In our test: 3,450 tokens became 406.
2. **Start with the small model.** Only hard questions go to the large one. Our model assumes 20%.
3. **One inference profile per team,** with a `Team` tag, so the tokens land on that team's bill.
4. **No test endpoint without an end time.** It exists for an evaluation and is gone afterwards.

**Why.** AI is more than half of the platform's bill as built ($2,146 of $4,001), and most of that is tokens we send again and again.

**What we accept.** Choosing chapters can miss the right one, and a small model can be wrong. So a change to the rules goes through the evaluation gate first (TRK2.05 shows one). **We didn't measure quality here, only cost.**

**What we don't do.** We don't stop the model when a budget is reached. A claims assistant that goes silent on the 24th is worse than an expensive one. The alert goes to a person.
