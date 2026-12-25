"""SageMaker unpacks model.tar.gz into /opt/ml/model, then calls /ping and /invocations on 8080. llama.cpp answers on 8081."""
import os, subprocess, urllib.error, urllib.request
from http.server import BaseHTTPRequestHandler, ThreadingHTTPServer

subprocess.Popen(["/app/llama-server", "-m", "/opt/ml/model/model.gguf", "--host", "127.0.0.1", "--port", "8081", "-c", "4096",
                  "-np", "2", "-t", str(os.cpu_count() or 2)])


class Handler(BaseHTTPRequestHandler):
    def _pass(self, path, data=None, timeout=5):
        try:
            with urllib.request.urlopen(urllib.request.Request("http://127.0.0.1:8081" + path, data=data,
                                        headers={"Content-Type": "application/json"}), timeout=timeout) as r:
                code, body = r.status, r.read()
        except urllib.error.HTTPError as e:
            code, body = e.code, e.read()
        except OSError:
            code, body = 503, b"{}"
        self.send_response(code); self.send_header("Content-Type", "application/json"); self.send_header("Content-Length", str(len(body)))
        self.end_headers(); self.wfile.write(body)

    def do_GET(self):
        self._pass("/health")

    def do_POST(self):
        self._pass("/v1/chat/completions", self.rfile.read(int(self.headers["Content-Length"])), 58)

    def log_message(self, *a):
        pass


ThreadingHTTPServer(("0.0.0.0", 8080), Handler).serve_forever()
