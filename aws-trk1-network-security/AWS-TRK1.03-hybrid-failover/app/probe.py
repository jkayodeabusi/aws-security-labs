"""Claims reader for AWS-TRK1.03. One function, three modes (the event's "mode"):
  once     resolve the archive name and read one record            -> exhibit D
  loop     read the record once a second for "seconds" (default 120) -> exhibit H (the failover gap)
  resolve  resolve a list of names ("names")                         -> exhibits D and F (from the dev VPC)
Every result carries a UTC timestamp so the failover timeline can line it up with the tunnel logs."""
import json, os, socket, time, urllib.request
from datetime import datetime, timezone

HOST = os.environ.get("ARCHIVE_HOST", "archive.halcyon.internal")
PORT = int(os.environ.get("ARCHIVE_PORT", "8080"))
RECORD = "/claims/CLM-1001.json"


def now():
    return datetime.now(timezone.utc).isoformat(timespec="milliseconds")


def resolve(name):
    try:
        return sorted({a[4][0] for a in socket.getaddrinfo(name, None, socket.AF_INET)})
    except socket.gaierror as e:
        return f"NXDOMAIN or no answer ({e.strerror})"


def read(ip, timeout=1.0):
    t0 = time.monotonic()
    try:
        with urllib.request.urlopen(f"http://{ip}:{PORT}{RECORD}", timeout=timeout) as r:
            body = json.loads(r.read())
        return {"t": now(), "ok": True, "ms": round((time.monotonic() - t0) * 1000), "claim": body.get("claim_id")}
    except Exception as e:  # timeouts, resets, refusals: all count as a failed read
        return {"t": now(), "ok": False, "ms": round((time.monotonic() - t0) * 1000), "err": type(e).__name__}


def handler(event, _ctx):
    mode = (event or {}).get("mode", "once")
    if mode == "resolve":
        return {"t": now(), "answers": {n: resolve(n) for n in event.get("names", [HOST])}}

    ips = resolve(HOST)
    if not isinstance(ips, list):
        return {"t": now(), "name": HOST, "answer": ips, "ok": False}
    ip = ips[0]
    if mode == "once":
        return {"name": HOST, "answer": ips, **read(ip, timeout=3.0)}

    # loop: one read a second, by the resolved IP (DNS also crosses the link, and we measure the link)
    seconds = int(event.get("seconds", 120))
    results, start = [], time.monotonic()
    while time.monotonic() - start < seconds:
        tick = time.monotonic()
        r = read(ip)
        results.append(r)
        print(json.dumps(r))  # also in CloudWatch Logs
        time.sleep(max(0.0, 1.0 - (time.monotonic() - tick)))
    ok = sum(r["ok"] for r in results)
    return {"name": HOST, "ip": ip, "reads": len(results), "ok": ok, "failed": len(results) - ok, "results": results}
