"""Samples every 10 s after Region A is failed: Route 53's answer (from a us-east resolver) and which Region
Global Accelerator serves. Writes evidence/C-D-failover-watch.json with the time each one moved to Region B."""
import json, sys, time
from collections import Counter
from datetime import datetime, timezone
from pathlib import Path
sys.path.insert(0, str(Path(__file__).resolve().parent))
import lab  # noqa: E402

o = lab.outputs()
cut = sys.argv[1] if len(sys.argv) > 1 else None
samples, moved = [], {}
for i in range(int(sys.argv[2]) if len(sys.argv) > 2 else 24):
    t = datetime.now(timezone.utc).strftime("%H:%M:%S")
    ans = lab.api_answers(o)
    ga = dict(Counter(lab.http(f"http://{o['ga_dns']}/report")[1].get("X-HailWatch-Region", "none") for _ in range(4))) if o.get("ga_dns") else {}
    s = {"t": t, "dns": ans, "ga": ga}
    samples.append(s)
    print(json.dumps(s))
    if "dns" not in moved and any("us-west-2" in r for r in ans.get("from us-east resolver", [])):
        moved["dns"] = t
    if "ga" not in moved and ga and set(ga) == {"us-west-2"}:
        moved["ga"] = t
    if len(moved) == 2:
        break
    time.sleep(10)
lab.save("C-D-failover-watch.json", {"region_a_failed_at": cut, "moved_to_region_b": moved, "samples": samples})
print("moved:", moved, "cut:", cut)
