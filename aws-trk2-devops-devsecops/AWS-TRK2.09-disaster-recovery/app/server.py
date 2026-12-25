"""The claims service: one small web server per machine. It says which zone and Region answered."""
import json, os, time, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse
import boto3
from botocore.config import Config

IMDS = "http://169.254.169.254/latest/"
tok = urllib.request.urlopen(urllib.request.Request(IMDS + "api/token", method="PUT", headers={"X-aws-ec2-metadata-token-ttl-seconds": "300"})).read().decode()
ZONE = urllib.request.urlopen(urllib.request.Request(IMDS + "meta-data/placement/availability-zone", headers={"X-aws-ec2-metadata-token": tok})).read().decode()
REGION = ZONE[:-1]
FAST = Config(connect_timeout=1, read_timeout=2, retries={"total_max_attempts": 1}, max_pool_connections=30)
table = boto3.resource("dynamodb", region_name=REGION, config=FAST).Table(os.environ["TABLE"])
MODELS = [("us-east-1", "us.amazon.nova-lite-v1:0"), ("us-west-2", "us.amazon.nova-lite-v1:0"), ("us-west-2", "us.amazon.nova-micro-v1:0")]


def ask(q):
    """Try the model here, then in the other Region, then a smaller one. If nobody answers, use the approved answer we saved."""
    tried = []
    for region, model in MODELS:
        t = time.time()
        try:
            r = boto3.client("bedrock-runtime", region_name=region, config=FAST).converse(modelId=model, messages=[{"role": "user", "content": [{"text": q}]}], inferenceConfig={"maxTokens": 100})
            return {"answer": r["output"]["message"]["content"][0]["text"], "from": f"{model} in {region}", "tried": tried}
        except Exception as e:
            tried.append(f"{model} in {region}: {type(e).__name__} after {(time.time() - t) * 1000:.0f} ms")
    return {"answer": "Your claim is safe, and we have it. An adjuster will call you today.", "from": "the saved answer", "tried": tried}


class H(BaseHTTPRequestHandler):
    protocol_version = "HTTP/1.1"

    def send(self, code, body):
        b = json.dumps({**body, "zone": ZONE, "region": REGION}).encode()
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(b))); self.end_headers(); self.wfile.write(b)

    def do_GET(self):
        u = urlparse(self.path); q = {k: v[0] for k, v in parse_qs(u.query).items()}
        try:
            if u.path == "/health":  # only says "the server is up". That's what most health checks do.
                return self.send(200, {"ok": True})
            if u.path == "/claim":
                return self.send(200, {"claim": table.get_item(Key={"id": q["id"][:40]}).get("Item")})
            if u.path == "/ask":
                return self.send(200, ask(q.get("q", "Is hail damage covered?")[:300]))
            self.send(404, {})
        except Exception as e:
            self.send(503, {"error": type(e).__name__})

    def do_POST(self):
        try:
            b = json.loads(self.rfile.read(min(int(self.headers.get("Content-Length", 0)), 2000)))
            table.put_item(Item={"id": str(b["id"])[:40], "note": str(b.get("note", ""))[:200], "saved": str(time.time()), "zone": ZONE})
            self.send(200, {"saved": b["id"]})
        except Exception as e:
            self.send(503, {"error": type(e).__name__})

    def log_message(self, *a):
        pass


ThreadingHTTPServer(("", 8080), H).serve_forever()
