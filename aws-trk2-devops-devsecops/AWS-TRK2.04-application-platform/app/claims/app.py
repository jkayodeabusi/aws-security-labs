"""Three of Halcyon's five workloads, from one image. MODE picks which one runs.

  claims   the claims API: asks `rates` for a price (Service Connect) and a Bedrock model for a sentence
  rates    the internal price table: no public address, no AWS permissions
  portal   the partner portal's small web page (ECS Express Mode)
"""
import json
import os
import urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

MODE = os.environ.get("MODE", "portal")
RATES = {"windscreen": 420, "hail": 1850, "bumper": 760}
QUESTION = "In one plain sentence, tell a customer their {damage} claim has a repair estimate of {usd} US dollars."


def rate(damage):
    if damage not in RATES:
        raise ValueError("damage must be one of " + ", ".join(sorted(RATES)))
    return {"damage": damage, "usd": RATES[damage], "from": "rates"}


def estimate(damage):
    if damage not in RATES:  # check before calling another service
        raise ValueError("damage must be one of " + ", ".join(sorted(RATES)))
    with urllib.request.urlopen(f"{os.environ['RATES_URL']}/rate?damage={damage}", timeout=5) as r:
        return dict(json.loads(r.read()), served_by="claims")


def assist(damage):
    import boto3
    e = estimate(damage)
    try:
        r = boto3.client("bedrock-runtime", region_name=os.environ.get("AWS_REGION", "us-east-1")).converse(
            modelId=os.environ["MODEL"], inferenceConfig={"maxTokens": 80},
            messages=[{"role": "user", "content": [{"text": QUESTION.format(**e)}]}])
        e["sentence"] = r["output"]["message"]["content"][0]["text"]
    except Exception as x:  # the price still reaches the customer when the model can't answer
        e["sentence"], e["model_error"] = f"Your {damage} claim has a repair estimate of {e['usd']} US dollars.", type(x).__name__
    return e


ROUTES = {"rates": {"/rate": rate}, "claims": {"/estimate": estimate, "/assist": assist}, "portal": {}}


class Handler(BaseHTTPRequestHandler):
    def reply(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urlparse(self.path)
        damage = parse_qs(url.query).get("damage", [""])[0]
        if url.path in ("/", "/health"):
            return self.reply(200, {"status": "ok", "service": MODE})
        try:
            route = ROUTES[MODE].get(url.path)
            self.reply(200, route(damage)) if route else self.reply(404, {"error": "not found"})
        except ValueError as e:
            self.reply(400, {"error": str(e)})
        except Exception as e:
            self.reply(502, {"error": type(e).__name__})

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("", 8000), Handler).serve_forever()
