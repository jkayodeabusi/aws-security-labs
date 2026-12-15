"""AWS-TRK1.03 · the AI teammate: the failover timeline (exhibits H and I).
CODE builds the timeline from evidence/H-failover-raw.json: every line cites its source
(reader result #n, VPN tunnel log event id, or VPN telemetry snapshot). The model only writes it up,
and is told to cite line IDs and add no facts. If Bedrock refuses (quota, access), the model step is
skipped and the code timeline stands on its own.
  python scripts/failover_timeline.py [--model MODEL_ID] [--region us-east-1]"""
import argparse, json
from datetime import datetime
from pathlib import Path

EVID = Path(__file__).resolve().parent.parent / "evidence"


def ts(s):
    return datetime.fromisoformat(s.replace("Z", "+00:00"))


def build(raw):
    lines, reads = [], (raw.get("reader") or {}).get("results", [])
    cut = ts(raw["cut"])
    lines.append(("L1", raw["cut"], "stress test", f"tunnel 1 cut on the router (all traffic to and from {raw['tunnel1_outside']} dropped)", "failover.sh"))

    before = [i for i, r in enumerate(reads) if r["ok"] and ts(r["t"]) <= cut]
    fails = [i for i, r in enumerate(reads) if not r["ok"]]
    after = [i for i, r in enumerate(reads) if r["ok"] and fails and i > fails[0]]
    if before:
        i = before[-1]; lines.append(("L2", reads[i]["t"], "reader", f"last good read before the cut ({reads[i]['ms']} ms)", f"reader#{i}"))
    if fails:
        i = fails[0]; lines.append(("L3", reads[i]["t"], "reader", f"first failed read ({reads[i].get('err')})", f"reader#{i}"))
    if after:
        i = after[0]; lines.append(("L4", reads[i]["t"], "reader", f"first good read after the cut, now on tunnel 2 ({reads[i]['ms']} ms)", f"reader#{i}"))
    lines.append(("L5", raw["restored"], "stress test", "tunnel 1 restored on the router (drop rules removed)", "failover.sh"))

    seen, tn = set(), 0
    for s in raw.get("telemetry", []):
        for t in sorted(s["tunnels"], key=lambda x: x["tunnel"]):
            key = (t["tunnel"], t["status"])
            if key not in seen:
                seen.add(key)
                if ts(s["t"]) >= cut:
                    tn += 1
                    lines.append((f"T{tn}", s["t"], "VPN telemetry", f"tunnel {t['tunnel']} {t['status']} · {t['routes']} route(s) · {t['message']}".strip(), f"telemetry@{s['t']}"))

    vn = 0
    for e in raw.get("vpn_logs", []):
        try:
            m = json.loads(e["message"])
        except ValueError:
            m = {"details": e["message"]}
        detail = str(m.get("details") or m.get("event") or e["message"][:160])
        if detail.startswith(("sending packet", "received packet")):
            continue  # packet-level noise; the event lines around it say what happened
        if ts(e["t"]) >= cut and raw["tunnel1_outside"] in (e["stream"] + e["message"]):
            vn += 1
            lines.append((f"V{vn}", e["t"], "VPN tunnel log (tunnel 1)", detail[:150], f"vpn-log:{e['id'][:24]}"))

    lines = [(i, ts(t).isoformat(timespec="milliseconds"), *rest) for i, t, *rest in lines]
    lines.sort(key=lambda x: x[1])
    gap = None
    if before and after:
        gap = round((ts(reads[after[0]]["t"]) - ts(reads[before[-1]]["t"])).total_seconds(), 1)
    summary = {"reads": len(reads), "failed": len(fails), "gap_seconds": gap,
               "outage_note": "gap = last good read before the cut to the first good read after it"}
    return lines, summary


def render(lines, summary):
    out = ["# Exhibit H · Failover timeline (built by code from the lab's own logs)", "",
           f"**Reads:** {summary['reads']} · **failed:** {summary['failed']} · **measured gap:** {summary['gap_seconds']} s ({summary['outage_note']})", "",
           "| Line | Time (UTC) | Source | What happened | Cites |", "|---|---|---|---|---|"]
    out += [f"| {i} | {t[11:23]} | {src} | {what} | `{cite}` |" for i, t, src, what, cite in lines]
    return "\n".join(out) + "\n"


def model_writeup(md, model, region):
    import boto3
    prompt = ("You are writing a post-incident note for a claims operations manager. Using ONLY the timeline below, "
              "explain in at most 120 words what happened when tunnel 1 failed and how long claims reads were interrupted. "
              "Cite the Line ID in brackets after every statement, e.g. [L3]. Do not add facts that are not in the table.\n\n" + md)
    r = boto3.client("bedrock-runtime", region_name=region).converse(
        modelId=model, messages=[{"role": "user", "content": [{"text": prompt}]}], inferenceConfig={"maxTokens": 400, "temperature": 0})
    return r["output"]["message"]["content"][0]["text"]


if __name__ == "__main__":
    ap = argparse.ArgumentParser()
    ap.add_argument("--model", default="us.amazon.nova-lite-v1:0")
    ap.add_argument("--region", default="us-east-1")
    a = ap.parse_args()
    raw = json.loads((EVID / "H-failover-raw.json").read_text(encoding="utf-8"))
    lines, summary = build(raw)
    md = render(lines, summary)
    (EVID / "H-failover-timeline.md").write_text(md, encoding="utf-8")
    (EVID / "H-failover-timeline.json").write_text(json.dumps({"summary": summary, "lines": lines}, indent=2), encoding="utf-8")
    print(md)
    try:
        text = model_writeup(md, a.model, a.region)
        (EVID / "I-model-writeup.md").write_text(f"# Exhibit I · The model's write-up ({a.model})\n\n{text}\n", encoding="utf-8")
        print("== Exhibit I (model)\n" + text)
    except Exception as e:  # quota 0, no model access, throttling: the code timeline still stands
        msg = f"model step skipped: {type(e).__name__}: {str(e)[:200]}"
        (EVID / "I-model-writeup.md").write_text(f"# Exhibit I · not captured\n\n{msg}\n", encoding="utf-8")
        print(msg)
