"""Claims documents service. Small on purpose: this lab is about how it gets here."""
import json, os
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer
import requests


class H(BaseHTTPRequestHandler):
    def do_GET(self):
        body = json.dumps({"service": "documents", "status": "ok", "requests": requests.__version__}).encode()
        self.send_response(200); self.send_header("Content-Type", "application/json"); self.end_headers(); self.wfile.write(body)


if __name__ == "__main__":
    ThreadingHTTPServer(("", int(os.environ.get("PORT", 8000))), H).serve_forever()
