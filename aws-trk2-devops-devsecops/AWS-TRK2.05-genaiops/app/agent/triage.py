"""How one claim is triaged. The agent and the release gate both import this file, so the gate tests exactly what ships."""
import json
import boto3

ROUTES = ("FAST_TRACK", "ADJUSTER", "FRAUD_REVIEW")
SCHEMA = {"type": "object", "properties": {"reason": {"type": "string", "minLength": 15, "maxLength": 160}, "route": {"enum": list(ROUTES)}},
          "required": ["reason", "route"], "additionalProperties": False}


# The model writes its reason before it picks the route. Without this line small models picked the route blind and got half of them wrong.
ANSWER = '\nAnswer with JSON: {"reason": "<one short sentence>", "route": "<FAST_TRACK, ADJUSTER or FRAUD_REVIEW>"}'


def fill(template, claim):
    return template.replace("{{claim}}", claim).rstrip() + ANSWER


def ask_model(prompt, backend, model, region="us-east-1", post=None):
    """backend: 'sagemaker' (the self-hosted model) or 'bedrock'. `post` lets the build test a model before it's hosted."""
    if backend == "bedrock":
        r = boto3.client("bedrock-runtime", region_name=region).converse(
            modelId=model, messages=[{"role": "user", "content": [{"text": prompt}]}],
            inferenceConfig={"temperature": 0, "maxTokens": 120})
        return r["output"]["message"]["content"][0]["text"]
    body = json.dumps({"messages": [{"role": "user", "content": prompt}], "temperature": 0, "max_tokens": 120, "cache_prompt": True,
                       "chat_template_kwargs": {"enable_thinking": False},
                       "response_format": {"type": "json_object", "schema": SCHEMA}})
    if post:
        raw = post(body)
    else:
        raw = boto3.client("sagemaker-runtime", region_name=region).invoke_endpoint(
            EndpointName=model, ContentType="application/json", Body=body)["Body"].read()
    return json.loads(raw)["choices"][0]["message"]["content"]


def parse(text):
    """Anything that isn't a clear answer goes to a person."""
    try:
        d = json.loads(text[text.index("{"):text.rindex("}") + 1])
        if d.get("route") in ROUTES:
            return d["route"], str(d.get("reason", ""))[:200]
    except ValueError:
        pass
    return "ADJUSTER", "no clear answer from the model, so a person decides"


def triage(template, claim, backend, model, **kw):
    return parse(ask_model(fill(template, claim), backend, model, **kw))
