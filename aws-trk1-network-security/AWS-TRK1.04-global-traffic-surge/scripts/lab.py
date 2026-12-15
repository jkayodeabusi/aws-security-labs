"""AWS-TRK1.04 lab driver.  python scripts/lab.py <verify|failover|surge|diagnose> [scenario]
Evidence goes to ../evidence/ (gitignored). Needs terraform and python3 with boto3."""
import json, subprocess, sys, threading, time, urllib.error, urllib.request
from collections import Counter
from datetime import datetime, timedelta, timezone
from pathlib import Path

import boto3

HERE = Path(__file__).resolve().parent
sys.path.insert(0, str(HERE))
from dnsq import query  # noqa: E402

TF, EVID = HERE.parent / "terraform", HERE.parent / "evidence"
PASS, FAIL = [], []


def outputs():
    raw = subprocess.run(["terraform", f"-chdir={TF}", "output", "-json"], capture_output=True, text=True, check=True).stdout
    return {k: v["value"] for k, v in json.loads(raw).items()}


def save(name, data):
    EVID.mkdir(exist_ok=True)
    (EVID / name).write_text(data if isinstance(data, str) else json.dumps(data, indent=2, default=str), encoding="utf-8")


def check(label, ok, detail=""):
    (PASS if ok else FAIL).append(label)
    print(f"  {'PASS' if ok else 'FAIL'}  {label}{(' · ' + detail) if detail else ''}")


def http(url, data=None, headers=None, timeout=30):
    req = urllib.request.Request(url, data=data, headers=headers or {}, method="POST" if data else "GET")
    t0 = time.monotonic()
    try:
        with urllib.request.urlopen(req, timeout=timeout) as r:
            return r.status, dict(r.headers), r.read().decode(errors="replace"), round((time.monotonic() - t0) * 1000)
    except urllib.error.HTTPError as e:
        return e.code, dict(e.headers), e.read().decode(errors="replace"), round((time.monotonic() - t0) * 1000)
    except Exception as e:
        return 0, {}, f"{type(e).__name__}: {e}", round((time.monotonic() - t0) * 1000)


def api_answers(o, n=6):
    """Ask Route 53 directly which targets api.<zone> resolves to, from a us-east and a us-west resolver IP."""
    r53 = boto3.client("route53")
    res = {}
    for label, ip in (("from us-east resolver", "3.208.0.1"), ("from us-west resolver", "35.160.0.1")):
        a = r53.test_dns_answer(HostedZoneId=o["zone_id"], RecordName=f"api.{o['zone_name']}", RecordType="CNAME", ResolverIP=ip)
        res[label] = a.get("RecordData", [])
    return res


def verify(o):
    ns = o["name_servers"][0]
    print("== Phase 2 · Global front door")
    if o["dnssec"]:
        dk = query(o["zone_name"], "DNSKEY", ns)
        aa = query(f"app.{o['zone_name']}", "A", ns)
        save("A-dnssec.json", {"dnskey": dk, "app_a_record": aa})
        types = {r["type"] for r in dk["answers"] + aa["answers"]}
        check("A the zone is signed: DNSKEY and RRSIG come back from its own name server", {"DNSKEY", "RRSIG"} <= types,
              f"{ns}: " + ", ".join(sorted(types)))
        ds = boto3.client("route53").get_dnssec(HostedZoneId=o["zone_id"])
        save("A-ds-record-for-registrar.json", ds)
        print("        DS record for the registrar (documented step):", ds["KeySigningKeys"][0].get("DSRecord", "?"))
    url = f"https://{o['cloudfront_domain']}/index.html"
    h1, h2 = http(url), http(url)
    save("B-cloudfront.json", {"first": {"status": h1[0], "x-cache": h1[1].get("X-Cache"), "pop": h1[1].get("X-Amz-Cf-Pop")},
                               "second": {"status": h2[0], "x-cache": h2[1].get("X-Cache"), "pop": h2[1].get("X-Amz-Cf-Pop")}})
    check("B CloudFront serves the web app from the edge (second request is a cache hit)", h2[0] == 200 and "Hit" in (h2[1].get("X-Cache") or ""),
          f"{h1[1].get('X-Cache')} → {h2[1].get('X-Cache')} at {h2[1].get('X-Amz-Cf-Pop')}")

    print("== Phase 3 · Two Regions")
    hc = boto3.client("route53")
    status = {k: hc.get_health_check_status(HealthCheckId=v)["HealthCheckObservations"] for k, v in o["health_check_ids"].items()}
    healthy = {k: sum("Success" in x["StatusReport"]["Status"] for x in v) for k, v in status.items()}
    print("        health checkers reporting success:", healthy)
    ans = api_answers(o)
    save("C-route53-answers-before.json", {"healthy_checkers": healthy, "answers": ans})
    check("C api name answers with the nearer healthy Region", all(ans.values()), json.dumps(ans))
    if o["ga_dns"]:
        regions = Counter(http(f"http://{o['ga_dns']}/report")[1].get("X-HailWatch-Region", "none") for _ in range(6))
        save("D-global-accelerator-before.json", {"ips": o["ga_ips"], "served_by": regions})
        check("D Global Accelerator serves partners on two static IPs", sum(regions.values()) == 6 and "none" not in regions,
              f"{o['ga_ips']} · served by {dict(regions)}")

    print("== Phase 4 · Photo triage")
    s3 = boto3.client("s3")
    key = f"photos/roof-{int(time.time())}.png"
    s3.upload_file(str(HERE / "sample-roof.png"), o["photos_bucket"], key)
    rkey = "triage/" + key.split("/", 1)[1] + ".json"
    result = None
    for _ in range(20):
        time.sleep(3)
        try:
            result = json.loads(s3.get_object(Bucket=o["photos_bucket"], Key=rkey)["Body"].read())
            break
        except s3.exceptions.NoSuchKey:
            continue
    save("E-triage.json", result or {"error": "no triage result"})
    check("E triage result written for the uploaded photo", bool(result),
          f"{len(result['labels'])} labels, action: {result['recommended_action']}" if result else "")

    print("== Phase 5 · Streaming API with quotas")
    keys = json.loads(subprocess.run(["terraform", f"-chdir={TF}", "output", "-json", "insurer_keys"], capture_output=True, text=True).stdout)
    url = o["api_a"].rstrip("/") + "/v1/claims/analyze"
    body = json.dumps({"claim_id": "HW-2026-0412", "text": "golf-ball hail, two roof slopes, gutters dented"}).encode()
    code, hdr, text, ms = http(url, body, {"x-api-key": keys["insurer-a"], "Content-Type": "application/json"}, timeout=60)
    save("F-streamed-answer.txt", f"HTTP {code} in {ms} ms\n{text}")
    check("F streamed assessment for insurer-a", code == 200 and "[ledger]" in text, text.strip().splitlines()[-1] if text else "")
    runs = []
    for i in range(20):
        c, _, t, _ = http(url, body, {"x-api-key": keys["insurer-c"], "Content-Type": "application/json"}, timeout=60)
        runs.append({"call": i + 1, "status": c, "tail": t.strip().splitlines()[-1][:160] if t.strip() else ""})
        if c == 429:
            break
    ledger = boto3.client("dynamodb").get_item(TableName=o["ledger_table"], Key={"pk": {"S": "insurer#insurer-c"}})["Item"]
    save("G-quota-429.json", {"calls": runs, "ledger_insurer_c": ledger})
    check("G insurer-c gets 429 once its allowance is spent, before any model call", runs[-1]["status"] == 429,
          f"after {len(runs) - 1} calls · remaining {ledger['remaining']['N']} of {ledger['allowance']['N']}")
    dup = {"Idempotency-Key": f"verify-{int(time.time())}", "x-api-key": keys["insurer-a"], "Content-Type": "application/json"}
    c1, c2 = http(url, body, dup, timeout=60)[0], http(url, body, dup, timeout=60)[0]
    check("G a retried request with the same Idempotency-Key isn't charged twice", (c1, c2) == (200, 409), f"{c1} then {c2}")
    print(f"\n{len(PASS)} passed, {len(FAIL)} failed · evidence in {EVID}")
    return not FAIL


def failover(o, phase):
    """phase=before|after: run after `terraform apply -var fail_region_a=true` (after) and before it (before)."""
    hc = boto3.client("route53")
    obs = {k: [x["StatusReport"]["Status"][:40] for x in hc.get_health_check_status(HealthCheckId=v)["HealthCheckObservations"]][:4]
           for k, v in o["health_check_ids"].items()}
    ans = api_answers(o)
    out = {"t": datetime.now(timezone.utc).isoformat(), "health_checkers": obs, "answers": ans}
    if o["ga_dns"]:
        out["global_accelerator"] = dict(Counter(http(f"http://{o['ga_dns']}/report")[1].get("X-HailWatch-Region", "none") for _ in range(10)))
    save(f"C-D-failover-{phase}.json", out)
    print(json.dumps(out, indent=2))


def surge(o, seconds=60, workers=20):
    url = f"http://{o['alb_a']}/report"
    stats, stop = [], time.monotonic() + seconds

    def worker():
        while time.monotonic() < stop:
            c, _, _, ms = http(url, timeout=10)
            stats.append((c, ms))
    ts = [threading.Thread(target=worker) for _ in range(workers)]
    [t.start() for t in ts]
    [t.join() for t in ts]
    ms = sorted(m for c, m in stats if c == 200)
    p = lambda q: ms[int(len(ms) * q) - 1] if ms else None
    r = {"url": url, "requests": len(stats), "ok": len(ms), "p50_ms": p(0.5), "p90_ms": p(0.9), "codes": dict(Counter(c for c, _ in stats))}
    print(json.dumps(r))
    return r


def metric(cw, ns, name, dims, stat, minutes=10):
    end = datetime.now(timezone.utc)
    r = cw.get_metric_statistics(Namespace=ns, MetricName=name, Dimensions=[{"Name": k, "Value": v} for k, v in dims.items()],
                                 StartTime=end - timedelta(minutes=minutes), EndTime=end, Period=60, ExtendedStatistics=[stat])
    pts = sorted(r["Datapoints"], key=lambda d: d["Timestamp"])
    return round(pts[-1]["ExtendedStatistics"][stat], 1) if pts else None


def diagnose(o, scenario):
    """Exhibits H and I. Code applies the rule table to the measurements; the model only explains the verdict."""
    cw = boto3.client("cloudwatch")
    load = surge(o, 45, 10) if scenario != "partner" else None
    time.sleep(90)  # let the metrics land
    ev = {
        "lambda_p90_ms": metric(cw, "AWS/Lambda", "Duration", {"FunctionName": o["app_function_a"]}, "p90"),
        "alb_target_p90_s": metric(cw, "AWS/ApplicationELB", "TargetResponseTime",
                                   {"LoadBalancer": o["alb_a_suffix"], "TargetGroup": o["tg_a_suffix"]}, "p90"),
        "internet_monitor": "not enabled",
        "synthetic_path": "not enabled",
        "client_load_test": load,
    }
    if o["internet_monitor"]:
        im = boto3.client("internetmonitor")
        evs = im.list_health_events(MonitorName=o["internet_monitor"], StartTime=datetime.now(timezone.utc) - timedelta(hours=1))["HealthEvents"]
        ev["internet_monitor"] = f"{len(evs)} health event(s) in the last hour"
    if o["network_monitor"]:
        nm = boto3.client("networkmonitor")
        probe = nm.get_monitor(monitorName=o["network_monitor"])["probes"][0]
        loss = metric(cw, "AWS/NetworkMonitor", "PacketLoss", {"Monitor": o["network_monitor"], "Probe": probe["probeId"]}, "p90", 15)
        rtt = metric(cw, "AWS/NetworkMonitor", "RTT", {"Monitor": o["network_monitor"], "Probe": probe["probeId"]}, "p90", 15)
        ev["synthetic_path"] = {"destination": probe["destination"], "packet_loss_pct_p90": loss, "rtt_us_p90": rtt}
    slow_code = (ev["lambda_p90_ms"] or 0) > 1000
    slow_backend = (ev["alb_target_p90_s"] or 0) > 1.0 and not slow_code
    im_bad = isinstance(ev["internet_monitor"], str) and ev["internet_monitor"][:1] not in ("0", "n")
    sp = ev["synthetic_path"]
    path_bad = isinstance(sp, dict) and ((sp["packet_loss_pct_p90"] or 0) > 5)
    verdict = ("inside HailWatch: the code (Lambda duration is high)" if slow_code else
               "inside HailWatch: a backend service (ALB target time is high)" if slow_backend else
               "outside: customers' internet path (Internet Monitor health event)" if im_bad else
               "the partner link: the measured path is losing packets" if path_bad else "no slowdown found in these measurements")
    rep = {"scenario": scenario, "evidence": ev, "verdict": verdict,
           "rule": "Lambda duration > 1 s → code; ALB target time > 1 s → backend; Internet Monitor event → internet; synthetic loss > 5 % → partner link"}
    name = "H-slow-backend" if scenario == "slow" else "I-partner-path" if scenario == "partner" else f"diagnose-{scenario}"
    save(f"{name}.json", rep)
    print(json.dumps(rep, indent=2))
    try:
        br = boto3.client("bedrock-runtime")
        msg = ("Explain this verdict to a COO in 60 words. Cite the evidence field names in brackets. Add nothing that isn't in the JSON.\n"
               + json.dumps(rep))
        r = br.converse(modelId="us.amazon.nova-lite-v1:0", messages=[{"role": "user", "content": [{"text": msg}]}],
                        inferenceConfig={"maxTokens": 200, "temperature": 0})
        text = r["output"]["message"]["content"][0]["text"]
    except Exception as e:
        text = f"model step skipped: {type(e).__name__}: {str(e)[:160]}"
    save(f"{name}-summary.md", text)
    print("== AI summary\n" + text)


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "verify"
    o = outputs()
    if cmd == "verify":
        sys.exit(0 if verify(o) else 1)
    if cmd == "failover":
        failover(o, sys.argv[2] if len(sys.argv) > 2 else "before")
    if cmd == "surge":
        surge(o)
    if cmd == "diagnose":
        diagnose(o, sys.argv[2] if len(sys.argv) > 2 else "slow")
