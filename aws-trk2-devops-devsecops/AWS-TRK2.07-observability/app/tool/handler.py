"""The tool the assistant may call: the limits of one policy."""
import json, os
import boto3
ddb = boto3.resource("dynamodb").Table(os.environ["TABLE"])


def handler(event, context):
    r = ddb.get_item(Key={"pk": "policy", "sk": event["policy"]}).get("Item")
    out = {k: v for k, v in r.items() if k not in ("pk", "sk")} if r else {"error": "no such policy"}
    print(json.dumps({"event": "tool", "policy": event["policy"], "found": bool(r)}))
    return out
