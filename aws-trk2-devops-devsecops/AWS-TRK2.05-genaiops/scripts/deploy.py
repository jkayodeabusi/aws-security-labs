"""Release a prompt version: make a new agent version that uses it, wait until it's ready, then move the production endpoint."""
import sys, time
import boto3
runtime, prompt_version = sys.argv[1:3]
c = boto3.client("bedrock-agentcore-control", region_name="us-east-1")
r = c.get_agent_runtime(agentRuntimeId=runtime)
keep = ("agentRuntimeArtifact", "roleArn", "networkConfiguration", "protocolConfiguration", "lifecycleConfiguration", "description")
v = c.update_agent_runtime(agentRuntimeId=runtime, **{k: r[k] for k in keep if r.get(k)},
                           environmentVariables={**r["environmentVariables"], "PROMPT_VERSION": prompt_version})["agentRuntimeVersion"]


def wait(get, ok="READY"):
    for _ in range(60):
        s = get()["status"]
        if s == ok:
            return
        if "FAILED" in s:
            raise SystemExit(f"stopped: {s}")
        time.sleep(5)
    raise SystemExit("timed out")


wait(lambda: c.get_agent_runtime(agentRuntimeId=runtime, agentRuntimeVersion=v))
was = c.get_agent_runtime_endpoint(agentRuntimeId=runtime, endpointName="production")["liveVersion"]
c.update_agent_runtime_endpoint(agentRuntimeId=runtime, endpointName="production", agentRuntimeVersion=v)
wait(lambda: c.get_agent_runtime_endpoint(agentRuntimeId=runtime, endpointName="production"))
print(f"  agent version {v} uses prompt version {prompt_version}; production moved from version {was} to {v}")
