"""Halcyon's repair-estimate service. The same file runs on EC2, in a container, on Elastic Beanstalk and in Lambda.

RELEASE names the version. BREAK=1 is the lab's faulty release: it starts, its health check passes, and it fails on
every damage type that contains "hail". That's the point of the lab: a health check alone doesn't catch it.
"""
import json
import os
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from urllib.parse import parse_qs, urlparse

HERE = os.path.dirname(os.path.abspath(globals().get("__file__", "estimate.py")))  # no __file__ when a container runs it with python -c
try:  # Elastic Beanstalk bundles carry their version in a file
    with open(os.path.join(HERE, "release.json"), encoding="utf-8") as f:
        _file = json.load(f)
except OSError:
    _file = {}
RELEASE = os.environ.get("RELEASE") or _file.get("release", "1.0.0")
BREAK = (os.environ.get("BREAK") or str(_file.get("break", "0"))) == "1"

RATES = {"windscreen": 420, "hail": 1850, "bumper": 760}


def estimate(claim, damage):
    if not re.fullmatch(r"CLM-\d{4,6}", claim or ""):
        raise ValueError("claim must look like CLM-1234")
    if damage not in RATES:
        raise ValueError("damage must be one of " + ", ".join(sorted(RATES)))
    if BREAK and damage == "hail":
        raise RuntimeError("rate table missing for hail")
    return {"claim": claim, "damage": damage, "estimate_usd": RATES[damage], "release": RELEASE}


class Handler(BaseHTTPRequestHandler):
    def reply(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.send_header("X-Release", RELEASE)
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):
        url = urlparse(self.path)
        q = {k: v[0] for k, v in parse_qs(url.query).items()}
        if url.path in ("/", "/health"):
            return self.reply(200, {"status": "ok", "release": RELEASE})
        if url.path != "/estimate":
            return self.reply(404, {"error": "not found"})
        try:
            self.reply(200, estimate(q.get("claim"), q.get("damage")))
        except ValueError as e:
            self.reply(400, {"error": str(e)})
        except Exception as e:  # a bug in the release: the customer sees a 500
            self.reply(500, {"error": str(e), "release": RELEASE})

    def log_message(self, *args):
        pass


if __name__ == "__main__":
    port = int(os.environ.get("PORT", "8000"))
    ThreadingHTTPServer(("", port), Handler).serve_forever()
