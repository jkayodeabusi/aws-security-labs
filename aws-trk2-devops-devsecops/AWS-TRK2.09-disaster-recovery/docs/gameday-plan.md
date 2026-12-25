# The game-day plan

An AI assistant wrote the first draft from the Terraform code and the signed targets. Then two checks went over it: **AWS Resilience Hub** and **the first real run**. The last column shows what the AI had missed.

**Signed targets (made-up regulator):** back in 15 minutes (RTO), and at most 1 minute of work lost (RPO).

| | Draft | What the checks changed |
|---|---|---|
| **Who may stop it** | anyone on the call | One red button that works for everybody: an alarm that stops every experiment (`lab.py stop`). Press it once **before** the game day. |
| **Test 1: one zone** | "The load balancer will notice." | It didn't. It said 3 of 3 healthy while a third of the claims failed. A person has to look at **failed claims**, not at green servers. |
| **Test 2: the Region** | Run the plan. | Run it **from the standby Region**. And read the plan's own evaluation first: ours was missing permissions. |
| **Test 3: the copy** | Look at the `ReplicationLatency` metric. | It has **no number at all** while nothing is copied: it only measures copies that arrive. An alarm on "too high" stays quiet. Treat missing data as a breach, or better: write a claim here, read it over there. **Still to build.** |
| **Going home** | Not in the draft. | It's half of the plan. We measured it: 0 of 925 claims failed. |
| **The model** | "Bedrock has a fallback." | True, and all three models can say no at the same time. The last step must be a saved sentence. |
| **Runbooks and alarms** | Not in the draft. | Resilience Hub gave us 0 of 20 points for procedures and 2 of 20 for alarms. **Still to build.** |

**Who decides.** The plan never starts by itself. A person says "we go", because moving a Region by mistake is an outage too. In our test the script pressed the button at once, so our 71 seconds don't include the time a person needs to decide.

**Before each game day**
1. Tell the people who answer the phones.
2. Press the red button once, and see that it works.
3. `lab.py ready` and `lab.py plan`: both green, or nobody breaks anything.
4. One test at a time. Write down what you expect **before** you start.

**After each game day:** one page, with what surprised us, who fixes it, and the date of the next one.
