"""AWS-TRK1.02 | LINE 7 | exhibit H: read the Network Flow Monitor results for claims -> rival_quotes.
Needs enable_flow_monitor = true. Data shows ~20 minutes after the agent installs (one test took longer). Queries cover at most 60 minutes.
  python scripts/flowmonitor.py <monitor-name> [region] [minutes]
Prints the monitor state, then the top flows by data transferred, round-trip time and retransmissions.
"""
import sys
import time
from datetime import datetime, timedelta, timezone

import boto3

monitor = sys.argv[1]
region = sys.argv[2] if len(sys.argv) > 2 else "us-east-1"
minutes = min(int(sys.argv[3]) if len(sys.argv) > 3 else 60, 60)  # the API refuses ranges over 1 hour
fm = boto3.client("networkflowmonitor", region_name=region)

m = fm.get_monitor(monitorName=monitor)
print(f"monitor {m['monitorName']}: {m['monitorStatus']}")
for side in ("localResources", "remoteResources"):
    for r in m.get(side, []):
        print(f"  {side[:-9]:<6} {r['type']}  {r['identifier'].split('/')[-1]}")

end = datetime.now(timezone.utc)
start = end - timedelta(minutes=minutes)


def top(metric, category):
    q = fm.start_query_monitor_top_contributors(
        monitorName=monitor, startTime=start, endTime=end,
        metricName=metric, destinationCategory=category, limit=5)["queryId"]
    for _ in range(30):
        st = fm.get_query_status_monitor_top_contributors(monitorName=monitor, queryId=q)["status"]
        if st in ("SUCCEEDED", "FAILED", "CANCELED"):
            break
        time.sleep(2)
    if st != "SUCCEEDED":
        return None, [], st
    r = fm.get_query_results_monitor_top_contributors(monitorName=monitor, queryId=q)
    return r.get("unit"), r.get("topContributors", []), st


UNITS = {"DATA_TRANSFERRED": "bytes", "ROUND_TRIP_TIME": "microseconds", "RETRANSMISSIONS": "count"}
found = False
empty = []
# Traffic from claims to rival_quotes crosses the Transit Gateway; the service files it under INTER_VPC.
for category in ("TRANSIT_GATEWAY", "INTER_VPC"):
    for metric in ("DATA_TRANSFERRED", "ROUND_TRIP_TIME", "RETRANSMISSIONS"):
        unit, rows, st = top(metric, category)
        if st != "SUCCEEDED":
            print(f"\n-- {metric} | {category}: query {st}")
            continue
        if not rows:
            empty.append(f"{metric}/{category}")
            continue
        found = True
        print(f"\n-- top flows by {metric} | {category} | last {minutes} min ({unit or UNITS[metric]})")
        for c in rows:
            print(f"  {c.get('localIp', '?')} ({c.get('localInstanceId', '')}) -> "
                  f"{c.get('remoteIp', '?')}:{c.get('targetPort', '')} ({c.get('remoteInstanceId', '')})  value {c.get('value')}")
            print("    path: " + " > ".join(t.get("componentId", "?") for t in c.get("traversedConstructs", [])))

if not found:
    print("\nNo flows yet. AWS documents ~20 minutes before data shows: check the probe is Online in Systems Manager"
          " (Fleet Manager) and the association halcyon-trk102-flow-monitor-agent succeeded, then wait and re-run.")
elif empty:
    print(f"\nNo top contributors (nothing above zero yet) for: {', '.join(empty)}")

# The monitor's own CloudWatch metrics, including the network health indicator.
cw = boto3.client("cloudwatch", region_name=region)
dim = [{"Name": "MonitorId", "Value": m["monitorArn"]}]
print(f"\nCloudWatch AWS/NetworkFlowMonitor for this monitor | last {minutes} min:")
for name, stat in (("DataTransferred", "Sum"), ("RoundTripTime", "Average"), ("Retransmissions", "Sum"),
                   ("Timeouts", "Sum"), ("HealthIndicator", "Maximum")):
    pts = cw.get_metric_statistics(Namespace="AWS/NetworkFlowMonitor", MetricName=name, Dimensions=dim,
                                   StartTime=start, EndTime=end, Period=300, Statistics=[stat])["Datapoints"]
    if not pts:
        print(f"  {name:<16} no data yet")
        continue
    pts.sort(key=lambda x: x["Timestamp"])
    vals = [x[stat] for x in pts]
    agg = sum(vals) if stat == "Sum" else (max(vals) if stat == "Maximum" else sum(vals) / len(vals))
    # AWS documents RoundTripTime in microseconds; the datapoint's Unit label can say otherwise.
    unit = "microseconds" if name == "RoundTripTime" else ("" if name == "HealthIndicator" else pts[-1].get("Unit", ""))
    print(f"  {name:<16} {stat.lower()} {agg:,.1f} {unit}  ({len(pts)} x 5-min points)")
print("  HealthIndicator 0 = healthy: AWS sees no network problem on this path; 1 = an AWS network issue.")
