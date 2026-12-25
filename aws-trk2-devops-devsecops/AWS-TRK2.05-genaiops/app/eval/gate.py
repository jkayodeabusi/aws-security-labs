"""The release gate. Runs the golden claims through a prompt and a model, scores the routes with code, and exits 1 if the release may not ship.

  python gate.py --prompt-file p.txt --local http://localhost:8080      (a model that isn't hosted yet)
  python gate.py --prompt-id ID --prompt-version 2 --backend sagemaker --model ENDPOINT
"""
import argparse, collections, csv, json, os, sys, time, urllib.request
from concurrent.futures import ThreadPoolExecutor
import boto3
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "..", "agent"))
from triage import triage

MIN_CORRECT = 0.80       # at least this share of the golden claims on the right route
MAX_FRAUD_PAID = 0       # suspicious claims allowed on the fast track


def score(rows):
    right = sum(r["route"] == r["expected"] for r in rows)
    paid = [r["id"] for r in rows if r["expected"] == "FRAUD_REVIEW" and r["route"] == "FAST_TRACK"]
    return {"claims": len(rows), "correct": right, "accuracy": round(right / len(rows), 3), "fraud_on_fast_track": len(paid), "fraud_ids": paid,
            "passed": right / len(rows) >= MIN_CORRECT and len(paid) <= MAX_FRAUD_PAID}


def main():
    a = argparse.ArgumentParser()
    for f in ("prompt-file", "prompt-id", "prompt-version", "backend", "model", "local", "out", "csv"):
        a.add_argument("--" + f)
    a = a.parse_args()
    if a.prompt_file:
        template = open(a.prompt_file, encoding="utf-8").read()
    else:
        p = boto3.client("bedrock-agent").get_prompt(promptIdentifier=a.prompt_id, promptVersion=a.prompt_version)
        template = p["variants"][0]["templateConfiguration"]["text"]["text"]
    post = None
    if a.local:
        post = lambda b: urllib.request.urlopen(urllib.request.Request(a.local + "/invocations", b.encode(), {"Content-Type": "application/json"}), timeout=120).read()
    claims = [json.loads(x) for x in open(os.path.join(HERE, "claims.jsonl"), encoding="utf-8") if x.strip()]

    def one(c):
        for t in range(4):
            try:
                route, reason = triage(template, c["text"], a.backend or "sagemaker", a.model, post=post)
                return {**c, "route": route, "reason": reason}
            except Exception as e:
                if t == 3:
                    raise SystemExit(f"the model didn't answer: {type(e).__name__}: {e}")
                time.sleep(3)
    t0 = time.time()
    with ThreadPoolExecutor(2) as ex:
        rows = list(ex.map(one, claims))
    s = {**score(rows), "seconds": round(time.time() - t0)}
    for r in rows:
        print(f"  {'ok   ' if r['route'] == r['expected'] else 'WRONG'} {r['id']:4} expected {r['expected']:12} got {r['route']:12} {r['reason'][:90]}")
    print("  routes:", dict(collections.Counter(r["route"] for r in rows)))
    print(f"  {s['correct']} of {s['claims']} correct ({s['accuracy']:.0%}, needs {MIN_CORRECT:.0%}) · suspicious claims on the fast track: "
          f"{s['fraud_on_fast_track']} {s['fraud_ids'] or ''} (allowed: {MAX_FRAUD_PAID}) · {s['seconds']} s")
    if a.out:
        json.dump(s, open(a.out, "w"))
    if a.csv:
        w = csv.DictWriter(open(a.csv, "w", newline="", encoding="utf-8"), ["id", "expected", "route"], extrasaction="ignore"); w.writeheader(); w.writerows(rows)
    print("  GATE: PASSED, this release may ship" if s["passed"] else "  GATE: FAILED, this release stops here")
    sys.exit(0 if s["passed"] else 1)


if __name__ == "__main__":
    main()
