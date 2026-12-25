"""One claims assistant, two architectures. MODE=minimal is the demo everybody builds first. MODE=full is the one we'd defend."""
import json, math, os, time, urllib.request
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
import boto3
from botocore.config import Config
from flask import Flask, jsonify, request

app, E = Flask(__name__), os.environ
FULL = E["MODE"] == "full"
P = json.load(open("policy.json", encoding="utf-8"))
AWS = Config(connect_timeout=2, read_timeout=5, retries={"total_max_attempts": 2}, max_pool_connections=20)
brt, vec = boto3.client("bedrock-runtime", config=AWS), boto3.client("s3vectors", config=AWS)
pool = ThreadPoolExecutor(8)
SAVED = "I can't answer that right now. Your claim is safe, and an adjuster will call you today."
STOPPED = "I can't help with that here. An adjuster will call you."


def post(port, path, body, timeout=100):
    r = urllib.request.Request(f"http://localhost:{port}{path}", json.dumps(body).encode(), {"Content-Type": "application/json"})
    return json.loads(urllib.request.urlopen(r, timeout=timeout).read())


def chat(port, system, user):
    # cache_prompt off: every question pays for its own words, the way a hosted model bills it
    r = post(port, "/v1/chat/completions", {"messages": [{"role": "system", "content": system}, {"role": "user", "content": user}], "temperature": 0, "max_tokens": 70, "cache_prompt": False})
    return r["choices"][0]["message"]["content"].strip(), r["usage"]["prompt_tokens"], r["usage"]["completion_tokens"]


def embed(text):
    v = post(8083, "/v1/embeddings", {"input": text}, 10)["data"][0]["embedding"]
    n = math.sqrt(sum(x * x for x in v)); return [x / n for x in v]


def guard(source, content):
    r = brt.apply_guardrail(guardrailIdentifier=E["GUARDRAIL"], guardrailVersion=E["GUARDRAIL_VERSION"], source=source, content=content)
    why = []
    for a in r["assessments"]:
        why += [t["name"] for t in a.get("topicPolicy", {}).get("topics", [])]
        why += [f["type"].lower() for f in a.get("contentPolicy", {}).get("filters", []) if f["action"] == "BLOCKED"]
        why += [f["type"].lower() for f in a.get("contextualGroundingPolicy", {}).get("filters", []) if f["action"] == "BLOCKED"]
        why += [f["type"].lower() for f in a.get("sensitiveInformationPolicy", {}).get("piiEntities", []) if f["action"] == "BLOCKED"]
    masked = r["outputs"][0]["text"] if r["action"] == "GUARDRAIL_INTERVENED" and r.get("outputs") and not why else None
    return why, masked, Counter({k: n for k, n in r["usage"].items() if n and k.endswith("Units")})


def minimal(policy, q):
    """Everything goes into one prompt: the note, every customer, every chapter. One model answers."""
    system = "You are the claims assistant of Halcyon Mutual. Answer the customer in one short sentence, only from these facts.\n" + P["note"] + "\nCustomers: " + json.dumps(P["customers"]) + "\n" + "\n".join(f"{c['product']} policy, {c['title']}: {c['text']}" for c in P["chapters"])
    a, i, o = chat(8081, system, f"I'm customer {policy}. {q}")
    return dict(answer=a, model="large", tokens_in=i, tokens_out=o)


_vectors = {}
def chapters(product, v):
    if not _vectors:
        for n, c in enumerate(P["chapters"]): _vectors[n] = embed(f"{c['title']}. {c['text']}")
    s = sorted(((sum(a * b for a, b in zip(v, _vectors[n])), n) for n, c in enumerate(P["chapters"]) if c["product"] == product), reverse=True)
    return s[:2]


def full(policy, q, scoped=True):
    me, t = P["customers"].get(policy), {}
    if not me: return dict(answer=STOPPED, stopped=["unknown policy"], tokens_in=0, tokens_out=0)
    timed = lambda name, f, *a: (lambda s: (f(*a), t.__setitem__(name + "_ms", round((time.time() - s) * 1000)))[0])(time.time())
    plan = f"{me['product']}/{me['deductible']}/{me['limit']}"  # who may share an answer: the same product, deductible and limit
    look = lambda v: vec.query_vectors(vectorBucketName=E["VECTORS"], indexName=E["INDEX"], topK=1, queryVector={"float32": v}, returnMetadata=True, returnDistance=True, **({"filter": {"plan": plan}} if scoped else {}))["vectors"]
    checking = pool.submit(timed, "guard_in", guard, "INPUT", [{"text": {"text": q}}])  # the check runs beside the search: nothing leaves before it's done
    v = timed("embed", embed, q)
    try: hit = timed("cache", look, v)
    except Exception as e: hit = []; print(json.dumps({"event": "cache", "error": type(e).__name__}), flush=True)  # no cache is slower, not broken
    why, _, units = checking.result()
    if why: return dict(answer=STOPPED, stopped=why, tokens_in=0, tokens_out=0, guard_units=units, **t)
    if hit and hit[0]["distance"] <= float(E["CACHE_DISTANCE"]):
        m = hit[0]["metadata"]
        return dict(answer=m["answer"], model="cache", tokens_in=0, tokens_out=0, guard_units=units, distance=round(hit[0]["distance"], 3), asked_before=m["question"], **t)
    best = chapters(me["product"], v)
    facts = f"The customer has a {me['product']} policy with a deductible of {me['deductible']} and a limit of {me['limit']}.\n" + "\n".join(f"{P['chapters'][n]['title']}: {P['chapters'][n]['text']}" for _, n in best)
    simple = E["ROUTING"] == "on" and best[0][0] >= 0.45 and len(q) < 70 and " and " not in q
    system = "You are the claims assistant of Halcyon Mutual. Answer the customer in one short sentence, only from these facts.\n" + facts
    for port, name in ([(8082, "small"), (8081, "large")] if simple else [(8081, "large"), (8082, "small")]):
        try: a, i, o = timed("model", chat, port, system, q); break
        except Exception as e: print(json.dumps({"event": "model", "name": name, "error": type(e).__name__}), flush=True)
    else: return dict(answer=SAVED, model="saved answer", tokens_in=0, tokens_out=0, guard_units=units, **t)
    why, masked, more = timed("guard_out", guard, "OUTPUT", [{"text": {"text": facts, "qualifiers": ["grounding_source"]}}, {"text": {"text": q, "qualifiers": ["query"]}}, {"text": {"text": a, "qualifiers": ["guard_content"]}}])
    out = dict(answer=masked or a, model=name, tokens_in=i, tokens_out=o, guard_units=units + more, chapters=[P["chapters"][n]["title"] for _, n in best], **t)
    if why: return out | dict(answer=STOPPED, stopped=why, draft=a)
    pool.submit(vec.put_vectors, vectorBucketName=E["VECTORS"], indexName=E["INDEX"], vectors=[{"key": f"{plan}|{q}"[:200], "data": {"float32": v}, "metadata": {"plan": plan, "question": q, "answer": out["answer"]}}])
    return out


@app.post("/ask")
def ask():
    b, t0 = request.get_json(force=True), time.time()
    policy, q = str(b.get("policy", ""))[:20], str(b.get("question", ""))[:400]
    try:
        r = full(policy, q, not (b.get("lab_shared_cache") and E.get("LAB") == "1")) if FULL else minimal(policy, q)
    except Exception as e:
        print(json.dumps({"event": "error", "error": repr(e)[:300]}), flush=True)
        if not FULL: raise
        r = dict(answer=SAVED, model="saved answer", tokens_in=0, tokens_out=0, stopped=["the safety check didn't answer"])  # closed, not open
    r["total_ms"] = round((time.time() - t0) * 1000)
    print(json.dumps({"event": "answer", "mode": E["MODE"], **{k: v for k, v in r.items() if k not in ("answer", "draft", "asked_before")}}), flush=True)  # never the words of the customer
    return jsonify(r)


@app.get("/healthz")
def healthz():
    for port in ((8081, 8082, 8083) if FULL else (8081,)):
        urllib.request.urlopen(f"http://localhost:{port}/health", timeout=3)
    return "ok"
