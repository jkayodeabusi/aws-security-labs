"""AWS-TRK1.02 · LINE 3: Cloud WAN Policy Dry Run for a policy version, then the predicted routes per segment.
Needs boto3 with the Dry Run API (botocore >= 1.44: `pip install --upgrade boto3`).
  python scripts/dryrun.py <core-network-id> <policy-version-id> [edge-location]
Dry Run is advisory: nothing goes live. Network Manager's API home Region is us-west-2.
"""
import sys
import time

import boto3

cn, ver = sys.argv[1], int(sys.argv[2])
edge = sys.argv[3] if len(sys.argv) > 3 else "us-east-1"
nm = boto3.client("networkmanager", region_name="us-west-2")

state = nm.get_core_network_policy(CoreNetworkId=cn, PolicyVersionId=ver)["CoreNetworkPolicy"].get("DryRunState")
if state not in ("PENDING", "RUNNING", "AVAILABLE"):   # not started yet, or STALE: (re)start it
    r = nm.start_core_network_policy_dry_run(CoreNetworkId=cn, PolicyVersionId=ver)
    state = r.get("DryRunState")
    print(f"Dry Run started for policy version {ver}: {state}")
for _ in range(90):   # wait until the prediction is ready
    if state == "AVAILABLE":
        break
    time.sleep(10)
    state = nm.get_core_network_policy(CoreNetworkId=cn, PolicyVersionId=ver)["CoreNetworkPolicy"].get("DryRunState")
print(f"Dry Run state: {state}")

for seg in ("dev", "prod", "shared"):
    routes, token = [], None
    while True:
        kw = dict(CoreNetworkId=cn, PolicyVersionId=ver, SegmentName=seg, EdgeLocation=edge)
        if token:
            kw["NextToken"] = token
        page = nm.list_core_network_dry_run_routes(**kw)
        routes += page.get("NetworkRoutes", [])
        token = page.get("NextToken")
        if not token:
            break
    print(f"\n== predicted routes · segment {seg} · edge {edge}")
    for rt in routes:
        change = rt.get("DryRunChangeState") or rt.get("ChangeState") or ""
        print(f"  {rt.get('DestinationCidrBlock', '?'):<16} {rt.get('Type', ''):<11} {rt.get('State', ''):<9} {change}")
    if not routes:
        print("  (none)")
