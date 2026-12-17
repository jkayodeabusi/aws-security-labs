"""Halcyon claims-status API (lab app). Standard library only."""
import json
import re
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
from pathlib import Path

VERSION = (Path(__file__).with_name("VERSION")).read_text().strip()
CLAIMS = {"CLM-1001": "approved", "CLM-1002": "in review", "CLM-1003": "awaiting documents"}
CLAIM_ID = re.compile(r"^CLM-\d{4}$")


def claim_status(claim_id):
    """Return (http_status, body) for a claim lookup."""
    if not CLAIM_ID.match(claim_id):
        return 400, {"error": "claim id must look like CLM-1234"}
    if claim_id not in CLAIMS:
        return 404, {"error": "no such claim"}
    return 200, {"claim": claim_id, "status": CLAIMS[claim_id]}


class Handler(BaseHTTPRequestHandler):
    def _send(self, code, body):
        data = json.dumps(body).encode()
        self.send_response(code)
        self.send_header("Content-Type", "application/json")
        self.send_header("Content-Length", str(len(data)))
        self.end_headers()
        self.wfile.write(data)

    def do_GET(self):  # noqa: N802
        if self.path == "/health":
            return self._send(200, {"ok": True})
        if self.path == "/version":
            return self._send(200, {"version": VERSION})
        m = re.match(r"^/claims/([^/]+)/status$", self.path)
        if m:
            return self._send(*claim_status(m.group(1)))
        return self._send(404, {"error": "not found"})

    def log_message(self, *_):
        pass


if __name__ == "__main__":
    ThreadingHTTPServer(("127.0.0.1", 8080), Handler).serve_forever()
