"""The claims-triage agent, as AgentCore Runtime runs it: GET /ping and POST /invocations on port 8080."""
import json, os
from datetime import datetime, timezone
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import boto3
from triage import triage

E = os.environ
REGION = E.get("AWS_REGION", "us-east-1")
_prompts = {}


def prompt(version):
    """A published prompt version never changes, so it can be cached for good."""
    if version not in _prompts:
        p = boto3.client("bedrock-agent", region_name=REGION).get_prompt(promptIdentifier=E["PROMPT_ID"], promptVersion=version)
        _prompts[version] = p["variants"][0]["templateConfiguration"]["text"]["text"]
    return _prompts[version]


def add_receipts(amounts, session):
    """Sums are done by code in a sandbox, not by the model."""
    core = boto3.client("bedrock-agentcore", region_name=REGION)
    ci = "aws.codeinterpreter.v1"
    sid = core.start_code_interpreter_session(codeInterpreterIdentifier=ci, name="receipts", sessionTimeoutSeconds=120)["sessionId"]
    try:
        r = core.invoke_code_interpreter(codeInterpreterIdentifier=ci, sessionId=sid, name="executeCode",
                                         arguments={"language": "python", "code": f"print(round(sum({[float(a) for a in amounts]}), 2))"})
        for ev in r["stream"]:
            if "result" in ev:
                return float((ev["result"].get("structuredContent") or {}).get("stdout") or ev["result"]["content"][0]["text"])
    finally:
        core.stop_code_interpreter_session(codeInterpreterIdentifier=ci, sessionId=sid)


def handle(req, session):
    core = boto3.client("bedrock-agentcore", region_name=REGION)
    actor = req.get("claim_id", "unknown")
    out = {"claim_id": actor, "prompt_version": E["PROMPT_VERSION"], "model": E["MODEL_ID"]}
    if req.get("recall"):  # what does the agent remember about this claim?
        ev = core.list_events(memoryId=E["MEMORY_ID"], actorId=actor, sessionId=req["recall"], maxResults=5)["events"]
        return {**out, "remembers": [p["conversational"]["content"]["text"] for e in ev for p in e["payload"] if "conversational" in p]}
    text = req["text"]
    if req.get("receipts"):
        out["receipts_total"] = add_receipts(req["receipts"], session)
        text += f" Receipts add up to {out['receipts_total']} dollars."
    route, reason = triage(prompt(E["PROMPT_VERSION"]), text, E["MODEL_BACKEND"], E["MODEL_ID"])
    out.update(route=route, reason=reason)
    if session:
        core.create_event(memoryId=E["MEMORY_ID"], actorId=actor, sessionId=session, eventTimestamp=datetime.now(timezone.utc),
                          payload=[{"conversational": {"role": "ASSISTANT", "content": {"text": f"Routed to {route}: {reason}"}}}])
    print(json.dumps({"event": "triage", **out}), flush=True)
    return out


class Handler(BaseHTTPRequestHandler):
    def _send(self, code, obj):
        b = json.dumps(obj).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b)))
        self.end_headers(); self.wfile.write(b)

    def do_GET(self):
        self._send(200, {"status": "Healthy"})

    def do_POST(self):
        try:
            req = json.loads(self.rfile.read(int(self.headers.get("Content-Length", 0))))
            self._send(200, handle(req, self.headers.get("X-Amzn-Bedrock-AgentCore-Runtime-Session-Id")))
        except Exception as e:
            print(json.dumps({"event": "error", "error": f"{type(e).__name__}: {e}"}), flush=True)
            self._send(500, {"error": type(e).__name__, "detail": str(e)[:300]})

    def log_message(self, *a):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
