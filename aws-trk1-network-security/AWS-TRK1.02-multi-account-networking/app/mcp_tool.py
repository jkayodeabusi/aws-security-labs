"""AWS-TRK1.02 MCP-style tool server behind VPC Lattice (Lambda target).

A minimal JSON-RPC 2.0 responder in the shape of the Model Context Protocol's tools/list and tools/call.
It is NOT a full MCP server (no session handling or streaming): it stands in for the claims agent's tools so the
lab can show the network control, which is VPC Lattice's auth policy deciding who may call each tool.
All data is fictional.
"""
import base64
import json
import os

TOOL = os.environ["TOOL_NAME"]  # policy_lookup | claim_history | authorise_payout

TOOLS = {
    "policy_lookup": {"description": "Look up a Halcyon policy by number",
                      "result": {"policy": "HM-204-118", "cover": "home, hail and storm", "excess_usd": 500}},
    "claim_history": {"description": "List a policyholder's previous claims",
                      "result": {"policy": "HM-204-118", "claims": [{"id": "C-88120", "type": "hail", "paid_usd": 7400}]}},
    "authorise_payout": {"description": "Authorise a claim payout (simulated: no money moves)",
                         "result": {"claim": "C-90311", "authorised": True, "amount_usd": 18250, "simulated": True}},
}


def reply(status, body):
    return {"statusCode": status, "headers": {"content-type": "application/json"},
            "body": json.dumps(body), "isBase64Encoded": False}


def handler(event, _ctx):
    # VPC Lattice passes the caller's identity in headers once the auth policy has allowed the request.
    headers = {k.lower(): v for k, v in (event.get("headers") or {}).items()}
    caller = headers.get("x-amzn-lattice-identity", "unknown")
    raw = event.get("body") or "{}"
    if event.get("is_base64_encoded"):
        raw = base64.b64decode(raw).decode()
    try:
        rpc = json.loads(raw)
    except json.JSONDecodeError:
        return reply(400, {"jsonrpc": "2.0", "error": {"code": -32700, "message": "parse error"}})

    method, rid = rpc.get("method"), rpc.get("id")
    if method == "tools/list":
        return reply(200, {"jsonrpc": "2.0", "id": rid,
                           "result": {"tools": [{"name": TOOL, "description": TOOLS[TOOL]["description"]}]}})
    if method == "tools/call":
        return reply(200, {"jsonrpc": "2.0", "id": rid,
                           "result": {"tool": TOOL, "content": TOOLS[TOOL]["result"], "called_by": caller}})
    return reply(400, {"jsonrpc": "2.0", "id": rid, "error": {"code": -32601, "message": f"unknown method {method!r}"}})
