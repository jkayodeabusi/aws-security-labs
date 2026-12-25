"""The claims assistant. One question goes through three steps: retrieval, a tool, and the model. Each step is a span."""
import json, os, time, urllib.request
import boto3
from flask import Flask, jsonify, request, send_file
from opentelemetry import trace

app = Flask(__name__)
E, REGION = os.environ, os.environ.get("AWS_REGION", "us-east-1")
lam = boto3.client("lambda", region_name=REGION)
tracer = trace.get_tracer("assistant")


def call(function, body):
    r = lam.invoke(FunctionName=function, Payload=json.dumps(body))
    out = json.loads(r["Payload"].read())
    if r.get("FunctionError"):
        raise RuntimeError(f"{function}: {out.get('errorMessage')}")
    return out


def step(name, times, **attributes):
    """A span with a name people understand, and the same number in the log."""
    class Step:
        def __enter__(self):
            self.t, self.cm = time.time(), tracer.start_as_current_span(name, attributes=attributes)
            self.span = self.cm.__enter__()
            return self.span

        def __exit__(self, *a):
            times[name + "_ms"] = round((time.time() - self.t) * 1000)
            return self.cm.__exit__(*a)
    return Step()


@app.post("/ask")
def ask():
    q, times, t0 = request.get_json(force=True), {}, time.time()
    policy, question = str(q.get("policy", ""))[:20], str(q.get("question", ""))[:300]
    with step("retrieval", times):
        clauses = call(E["RETRIEVAL"], {"question": question})["clauses"]
    with step("tool", times, **{"gen_ai.tool.name": "policy-limits"}):
        limits = call(E["TOOL"], {"policy": policy})
    prompt = (f"Answer the adjuster in one short sentence, only from these facts.\nPolicy {policy}: {json.dumps(limits)}\n"
              + "\n".join("Clause: " + c for c in clauses) + f"\nQuestion: {question}")
    with step("model", times, **{"gen_ai.operation.name": "chat", "gen_ai.request.model": E["MODEL_NAME"]}) as span:
        body = json.dumps({"messages": [{"role": "user", "content": prompt}], "temperature": 0, "max_tokens": 60, "cache_prompt": False}).encode()
        r = json.loads(urllib.request.urlopen(urllib.request.Request("http://localhost:8081/v1/chat/completions", body, {"Content-Type": "application/json"}), timeout=50).read())
        span.set_attribute("gen_ai.usage.input_tokens", r["usage"]["prompt_tokens"])
        span.set_attribute("gen_ai.usage.output_tokens", r["usage"]["completion_tokens"])
    ctx = trace.get_current_span().get_span_context()
    out = {"answer": r["choices"][0]["message"]["content"].strip(), "total_ms": round((time.time() - t0) * 1000), **times,
           "tokens_in": r["usage"]["prompt_tokens"], "tokens_out": r["usage"]["completion_tokens"]}
    print(json.dumps({"event": "answer", "policy": policy, **{k: v for k, v in out.items() if k != "answer"}, "trace_id": f"{ctx.trace_id:032x}"}), flush=True)
    return jsonify(out)


@app.get("/")
def page():
    html = open("page.html", encoding="utf-8").read()
    for k in ("RUM_ID", "RUM_POOL", "AWS_REGION"):
        html = html.replace("{{" + k + "}}", E.get(k, ""))
    return html


@app.get("/healthz")
def healthz():
    return "ok"
