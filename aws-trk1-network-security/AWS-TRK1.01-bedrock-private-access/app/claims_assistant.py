"""Halcyon Mutual claims assistant (AWS-TRK1.01 · Bedrock without public internet).

Runs inside the app tier of a VPC that has no route to the internet.
Actions (invoke with {"action": ...}):
  ask          {"question": "..."}  -> answer + cited claim documents, via the bedrock-agent-runtime endpoint
  egress_test                       -> tries to reach the public internet; it should be BLOCKED
  dns                               -> shows that AWS service names resolve to PRIVATE endpoint IPs here
  list_claims                       -> lists claim documents through the S3 gateway endpoint
It also answers HTTP requests from an internal ALB (GET /ask?q=...) for the partner PrivateLink option.
"""
import ipaddress
import json
import os
import socket
import time
import urllib.parse

import boto3
from botocore.config import Config

REGION = os.environ["AWS_REGION"]
KB_ID = os.environ["KB_ID"]
MODEL_ARN = os.environ["MODEL_ARN"]
BUCKET = os.environ["CLAIMS_BUCKET"]

_cfg = Config(connect_timeout=3, read_timeout=50, retries={"max_attempts": 1})
agent = boto3.client("bedrock-agent-runtime", config=_cfg)
s3 = boto3.client("s3", config=_cfg)


def ask(question: str) -> dict:
    started = time.time()
    resp = agent.retrieve_and_generate(
        input={"text": question},
        retrieveAndGenerateConfiguration={
            "type": "KNOWLEDGE_BASE",
            "knowledgeBaseConfiguration": {"knowledgeBaseId": KB_ID, "modelArn": MODEL_ARN},
        },
    )
    sources = sorted({
        ref["location"]["s3Location"]["uri"]
        for c in resp.get("citations", [])
        for ref in c.get("retrievedReferences", [])
        if ref.get("location", {}).get("s3Location")
    })
    return {"answer": resp["output"]["text"], "sources": sources, "seconds": round(time.time() - started, 2)}


def egress_test() -> dict:
    """Try a TCP connection to the first two public addresses of checkip (3 s each).
    (A plain urlopen would try every address the name returns, which can outlast the Lambda timeout.)"""
    host = "checkip.amazonaws.com"
    try:
        addrs = [a[4][0] for a in socket.getaddrinfo(host, 443, socket.AF_INET, socket.SOCK_STREAM)][:2]
    except Exception as exc:
        return {"internet": "BLOCKED", "host": host, "error": f"DNS {type(exc).__name__}"}
    tried = []
    for ip in addrs:
        try:
            with socket.create_connection((ip, 443), timeout=3):
                return {"internet": "REACHABLE", "host": host, "connected_to": ip}
        except Exception as exc:  # timeout is the expected result: no route, no SG rule
            tried.append(f"{ip}: {type(exc).__name__}")
    return {"internet": "BLOCKED", "host": host, "tried": tried}


def dns() -> dict:
    out = {}
    for name in (f"bedrock-agent-runtime.{REGION}.amazonaws.com",
                 f"bedrock-runtime.{REGION}.amazonaws.com",
                 "checkip.amazonaws.com"):
        try:
            ips = sorted({a[4][0] for a in socket.getaddrinfo(name, 443, proto=socket.IPPROTO_TCP)})
            out[name] = {"ips": ips, "private": all(ipaddress.ip_address(i).is_private for i in ips)}
        except Exception as exc:
            out[name] = {"error": type(exc).__name__}
    return out


def list_claims() -> dict:
    resp = s3.list_objects_v2(Bucket=BUCKET, Prefix="claims-docs/", MaxKeys=50)
    return {"bucket": BUCKET, "documents": [o["Key"] for o in resp.get("Contents", [])]}


def _alb_response(body: dict, status: int = 200) -> dict:
    return {
        "statusCode": status,
        "statusDescription": f"{status} {'OK' if status == 200 else 'Error'}",
        "isBase64Encoded": False,
        "headers": {"Content-Type": "application/json"},
        "body": json.dumps(body),
    }


def handler(event, context):
    # HTTP from the internal ALB (partner PrivateLink path)
    if isinstance(event, dict) and "elb" in event.get("requestContext", {}):
        params = event.get("queryStringParameters") or {}
        q = urllib.parse.unquote_plus(params.get("q", "What does Halcyon need before paying a hail claim?"))
        try:
            return _alb_response(ask(q))
        except Exception as exc:
            return _alb_response({"error": type(exc).__name__, "detail": str(exc)[:300]}, 502)

    action = (event or {}).get("action", "ask")
    try:
        if action == "ask":
            return ask(event.get("question", "What does Halcyon need before paying a hail claim?"))
        if action == "egress_test":
            return egress_test()
        if action == "dns":
            return dns()
        if action == "list_claims":
            return list_claims()
        return {"error": f"unknown action '{action}'"}
    except Exception as exc:
        # Surface the real reason (AccessDenied from an endpoint policy, connect timeout with no endpoint, ...)
        return {"action": action, "error": type(exc).__name__, "detail": str(exc)[:500]}
