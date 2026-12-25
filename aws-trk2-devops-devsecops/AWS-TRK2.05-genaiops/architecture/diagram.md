# Architecture · AWS-TRK2.05

```mermaid
flowchart LR
  author(["Prompt author"]) -- publishes a version --> pm["① Bedrock Prompt Management<br/>version 1, 2, 3"]
  build["CodeBuild<br/>build and score a model"] -- registers, pending --> reg["② SageMaker Model Registry<br/>score + approval"]
  person(["A person"]) -- approves --> reg
  reg -- only if approved --> ep["Model endpoint<br/>SageMaker, or Bedrock"]
  pm --> gate["③ Release gate<br/>24 golden claims<br/>can't deploy, can't approve"]
  gate -- asks --> ep
  gate -- passed --> deploy["④ Deploy step<br/>the only one that moves production"]
  gate -. failed .-> stop["Stops here"]
  deploy --> rt["⑤ AgentCore Runtime<br/>endpoint: production"]
  claim(["New claim"]) --> flow["⑥ Bedrock Flow"] --> rt
  rt --> ep
  rt --> tools["AgentCore Memory<br/>Code Interpreter"]
  flow -- suspicious --> hold["Hold and call"]
  flow -- the rest --> go["Continue"]
```

- **The agent and the gate import the same file** (`app/agent/triage.py`). So the gate tests exactly what ships.
- **Three roles, three jobs.** The gate's role can ask models and register candidates. The deploy role can move the agent. Neither can approve a model.
- **Two paths that don't meet:** a release (① to ⑤) and a claim (⑥). A failed release changes nothing for customers.
