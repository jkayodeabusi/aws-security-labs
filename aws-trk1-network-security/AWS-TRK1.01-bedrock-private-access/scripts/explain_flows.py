"""AI teammate for AWS-TRK1.01: "Where did our traffic actually go?"

1. Facts: CloudWatch Logs Insights reads the VPC Flow Logs and lists every destination the VPC sent traffic to.
2. Classification by code, not by the model: each destination is INSIDE the VPC, S3 VIA the gateway endpoint
   (its address is in the S3 prefix list), or OUTSIDE. The verdict comes from this step.
3. Explanation: Bedrock turns the table into plain language. If the model is unavailable, steps 1-2 still stand.

Note from the test deploy (2026-12-13): blocked egress attempts from the Lambda did not appear as REJECT
records, so "read the rejects" alone can't prove the design. Listing what DID leave can.

Usage:
  python explain_flows.py [--minutes 60] [--model amazon.nova-lite-v1:0]
Needs: boto3; logs:StartQuery/GetQueryResults, ec2:DescribeManagedPrefixLists/GetManagedPrefixListEntries,
and bedrock:InvokeModel (Converse) for step 3.
"""
import argparse
import ipaddress
import json
import subprocess
import time
from pathlib import Path

import boto3

QUERY = r"""
parse @message "* * * * * * * * * * * * * * * * * * * *" as version, account, eni, src, dst, srcport, dstport, proto, packets, bytes, start, end, action, status, vpc, subnet, direction, path, pktsrc, pktdst
| filter status = "OK" and direction = "egress"
| stats count(*) as flows, sum(bytes) as total_bytes, min(start) as first_seen by dst, dstport, action
| sort total_bytes desc
| limit 50
"""


def tf_output(name: str) -> str:
    tf_dir = Path(__file__).resolve().parent.parent / "terraform"
    return subprocess.run(["terraform", f"-chdir={tf_dir}", "output", "-raw", name],
                          capture_output=True, text=True, check=True).stdout.strip()


def s3_prefix_networks(ec2, region: str) -> list:
    pl = ec2.describe_managed_prefix_lists(
        Filters=[{"Name": "prefix-list-name", "Values": [f"com.amazonaws.{region}.s3"]}])["PrefixLists"][0]
    entries = ec2.get_managed_prefix_list_entries(PrefixListId=pl["PrefixListId"])["Entries"]
    return [ipaddress.ip_network(e["Cidr"]) for e in entries]


def classify(addr: str, vpc_nets: list, s3_nets: list) -> str:
    try:
        ip = ipaddress.ip_address(addr)
    except ValueError:
        return "?"
    if any(ip in n for n in vpc_nets):
        return "INSIDE VPC"
    if any(ip in n for n in s3_nets):
        return "S3 VIA GATEWAY ENDPOINT"
    return "OUTSIDE"


def main() -> None:
    ap = argparse.ArgumentParser()
    ap.add_argument("--region", default=None)
    ap.add_argument("--minutes", type=int, default=60)
    ap.add_argument("--model", default="amazon.nova-lite-v1:0")
    args = ap.parse_args()

    region = args.region or tf_output("region")
    group = tf_output("flow_log_group")
    vpc_nets = [ipaddress.ip_network(tf_output("vpc_cidr"))]
    v6 = tf_output("vpc_ipv6_cidr")
    if v6:
        vpc_nets.append(ipaddress.ip_network(v6))
    mode = tf_output("mode")

    logs = boto3.client("logs", region_name=region)
    s3_nets = s3_prefix_networks(boto3.client("ec2", region_name=region), region)
    now = int(time.time())
    qid = logs.start_query(logGroupName=group, startTime=now - args.minutes * 60, endTime=now,
                           queryString=QUERY)["queryId"]
    while True:
        res = logs.get_query_results(queryId=qid)
        if res["status"] in ("Complete", "Failed", "Cancelled", "Timeout"):
            break
        time.sleep(1)
    rows = [{f["field"]: f["value"] for f in r} for r in res.get("results", [])]
    if not rows:
        print(f"No egress records in {group} for the last {args.minutes} minutes. "
              "Run scripts/verify.sh, wait 1-2 minutes for Flow Logs to arrive, then try again.")
        return
    for r in rows:
        r["where"] = classify(r.get("dst", ""), vpc_nets, s3_nets)

    print(f"Mode: {mode}\n")
    print(f"{'first seen':<10} {'where':<24} {'destination':<40} {'port':>5} {'action':<7} {'flows':>6} {'bytes':>10}")
    for r in sorted(rows, key=lambda x: x.get("first_seen", "")):
        seen = time.strftime("%H:%M:%S", time.localtime(int(float(r.get("first_seen", 0)))))
        print(f"{seen:<10} {r['where']:<24} {r.get('dst',''):<40} {r.get('dstport',''):>5} {r.get('action',''):<7} "
              f"{r.get('flows',''):>6} {r.get('total_bytes',''):>10}")
    outside = [r for r in rows if r["where"] == "OUTSIDE" and r.get("action") == "ACCEPT"]
    verdict = ("HOLDING: no accepted traffic left for an address outside the VPC or the S3 gateway endpoint."
               if not outside else
               f"BREACHED: {len(outside)} destination(s) outside the VPC accepted traffic.")
    print(f"\nVerdict (computed from the table, not by the model): {verdict}")

    prompt = (
        "You are helping a network engineer read VPC Flow Logs. Design: the claims VPC has no internet gateway "
        "and no NAT; the app tier may reach only interface endpoints (inside the VPC) and S3 through a gateway "
        f"endpoint. Deployed mode: {mode}.\nEgress destinations, already classified by code:\n"
        + json.dumps(rows, indent=1) + f"\nComputed verdict: {verdict}\n"
        "In at most 8 short lines: say what the traffic inside the VPC most likely is (endpoint ENIs on 443), "
        "what the S3 rows are, and whether anything OUTSIDE needs investigating. Do not invent facts not in the "
        "table and do not change the verdict."
    )
    try:
        resp = boto3.client("bedrock-runtime", region_name=region).converse(
            modelId=args.model, messages=[{"role": "user", "content": [{"text": prompt}]}],
            inferenceConfig={"maxTokens": 500, "temperature": 0.2})
    except Exception as exc:  # the facts and the verdict above still stand without the model
        print(f"\n(AI teammate unavailable: {type(exc).__name__}: {str(exc)[:200]})")
        return
    print("\n--- AI teammate's reading (check it against the table above) ---")
    print(resp["output"]["message"]["content"][0]["text"])


if __name__ == "__main__":
    main()
