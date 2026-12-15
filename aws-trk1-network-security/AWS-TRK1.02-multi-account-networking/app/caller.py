"""AWS-TRK1.02 caller: runs in the claims VPC under one of three IAM roles (claims app, AI claims agent,
developer). verify.sh invokes it to test the network from the inside.

Actions (the Lambda event):
  {"action": "tcp",  "host": "10.46.10.x", "port": 8080}          plain TCP + HTTP GET over the Transit Gateway
  {"action": "call", "url": "https://...on.aws/", "sign": true,      HTTPS call to a VPC Lattice service,
   "method": "POST", "body": {...}}                                  signed with SigV4 or not
  {"action": "dns",  "name": "svc-....on.aws"}                       what the name resolves to inside the VPC
"""
import json
import os
import socket
import urllib.error
import urllib.request

import boto3
from botocore.auth import SigV4Auth
from botocore.awsrequest import AWSRequest

REGION = os.environ["AWS_REGION"]
ROLE = os.environ.get("CALLER_ROLE", "?")


def tcp(host, port, timeout=4):
    try:
        with socket.create_connection((host, int(port)), timeout=timeout):
            pass
    except Exception as e:  # timeout = no route (dropped), refused = reached but nothing listening
        return {"result": "NO_CONNECTION", "error": f"{type(e).__name__}: {e}"}
    try:
        with urllib.request.urlopen(f"http://{host}:{port}/", timeout=timeout) as r:
            return {"result": "CONNECTED", "status": r.status, "body": r.read(300).decode(errors="replace")}
    except Exception as e:
        return {"result": "CONNECTED", "http_error": f"{type(e).__name__}: {e}"}


def call(url, method="GET", body=None, sign=False, timeout=10):
    data = json.dumps(body).encode() if body is not None else None
    headers = {"content-type": "application/json"} if data else {}
    if sign:
        # VPC Lattice SigV4: service name vpc-lattice-svcs; the payload may be left unsigned.
        headers["x-amz-content-sha256"] = "UNSIGNED-PAYLOAD"
        creds = boto3.Session().get_credentials().get_frozen_credentials()
        req = AWSRequest(method=method, url=url, data=data, headers=headers)
        SigV4Auth(creds, "vpc-lattice-svcs", REGION).add_auth(req)
        headers = dict(req.headers.items())
    req = urllib.request.Request(url, data=data, headers=headers, method=method)
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return {"status": r.status, "body": r.read(600).decode(errors="replace")}
    except urllib.error.HTTPError as e:
        return {"status": e.code, "body": e.read(300).decode(errors="replace")}
    except Exception as e:
        return {"status": "NO_CONNECTION", "error": f"{type(e).__name__}: {e}"}


def dns(name):
    try:
        return {"name": name, "addresses": sorted({a[4][0] for a in socket.getaddrinfo(name, 443)})}
    except Exception as e:
        return {"name": name, "error": f"{type(e).__name__}: {e}"}


def handler(event, _ctx):
    action = event.get("action")
    if action == "tcp":
        out = tcp(event["host"], event.get("port", 8080))
    elif action == "call":
        out = call(event["url"], event.get("method", "GET"), event.get("body"), bool(event.get("sign")))
    elif action == "dns":
        out = dns(event["name"])
    else:
        out = {"error": f"unknown action {action!r}"}
    out["caller_role"] = ROLE
    return out
