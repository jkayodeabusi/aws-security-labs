"""The Flow's Lambda step: pass the claim to the production agent and hand back the route."""
import json, os, uuid
import boto3

core = boto3.client("bedrock-agentcore")


def handler(event, _):
    text = event["node"]["inputs"][0]["value"]
    r = core.invoke_agent_runtime(agentRuntimeArn=os.environ["AGENT_ARN"], qualifier="production", runtimeSessionId=f"flow-{uuid.uuid4()}",
                                  payload=json.dumps({"claim_id": "from-flow", "text": text}).encode())
    return json.loads(r["response"].read())["route"]
