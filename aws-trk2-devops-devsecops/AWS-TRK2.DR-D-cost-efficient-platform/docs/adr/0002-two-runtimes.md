# ADR 2: Two runtimes, and a third one needs an ADR

**Status:** accepted 2026-12-25

**Question.** Which runtime for which work?

| The work | Runtime | Why |
|---|---|---|
| Comes in bursts, finishes within minutes | **Lambda on Arm** | costs nothing while idle |
| Busy most of the day, or a long connection | **Fargate on Arm** | a busy task is the cheapest per job |
| Needs the Kubernetes API or its tools | **EKS**, one shared cluster | a cluster costs money before it does any work |

**Measured (2026-12-25, the same job):** Lambda on Arm with 512 MB: 45 ms, $0.50 for a million jobs. A Fargate task with 0.25 vCPU: 60 ms, $0.16 for a million, if it's busy **all month**. That task costs $7.21 a month. So Lambda is cheaper below about **14 million jobs a month** ($7.21 ÷ $0.50 per million), and Fargate above it.

**More memory isn't always more expensive.** On x86, 128 MB took 241 ms and 512 MB took 35 ms, and the larger one was cheaper. Measure your own job.

**How it's enforced.** The module accepts `lambda` and `fargate`. Anything else is refused with the sentence "write an ADR first".
