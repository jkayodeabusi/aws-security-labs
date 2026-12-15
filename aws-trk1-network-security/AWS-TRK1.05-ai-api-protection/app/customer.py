"""A caller in AWS (a different IP from the bot flood). By default, the paying customer (customer-acme) calling
/inference through CloudFront every 2 seconds for "seconds" (default 90). The lab also uses it for the slow drip:
a leaked key, a normal-looking SDK, every 1.5 s, under every rate limit (event: key, ua, interval, prompt)."""
import json, os, time, urllib.error, urllib.request


def call(key, ua, prompt):
    req = urllib.request.Request(os.environ["URL"], data=json.dumps({"prompt": prompt}).encode(),
                                 headers={"x-api-key": key, "Content-Type": "application/json", "User-Agent": ua}, method="POST")
    t0 = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=10) as r:
            return r.status, round((time.monotonic() - t0) * 1000)
    except urllib.error.HTTPError as e:
        return e.code, round((time.monotonic() - t0) * 1000)
    except Exception as e:
        return type(e).__name__, round((time.monotonic() - t0) * 1000)


def handler(event, _ctx):
    event = event or {}
    key, ua = event.get("key", os.environ["KEY"]), event.get("ua", "acme-claims-sdk/3.2")
    prompt = event.get("prompt", "Classify this support ticket.")
    out, end = [], time.monotonic() + int(event.get("seconds", 90))
    while time.monotonic() < end:
        code, ms = call(key, ua, prompt)
        out.append({"t": time.strftime("%H:%M:%S", time.gmtime()), "status": code, "ms": ms})
        time.sleep(float(event.get("interval", 2)))
    ok = sum(1 for r in out if r["status"] == 200)
    return {"calls": len(out), "ok": ok, "statuses": sorted({str(r["status"]) for r in out}), "results": out}
