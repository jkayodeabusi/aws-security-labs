"""AWS-TRK1.03 lab driver: verify (exhibits A-G), failover (exhibit H) and the shared helpers.
Run through scripts/verify.sh and scripts/failover.sh. Needs boto3 and terraform on PATH.
Evidence goes to ../evidence/ (gitignored: it holds account-specific IDs)."""
import json, subprocess, sys, threading, time
from datetime import datetime, timezone
from pathlib import Path

import boto3
from botocore.config import Config

HERE = Path(__file__).resolve().parent
TF = HERE.parent / "terraform"
EVID = HERE.parent / "evidence"
PASS, FAIL = [], []


def outputs():
    raw = subprocess.run(["terraform", f"-chdir={TF}", "output", "-json"], capture_output=True, text=True, check=True).stdout
    return {k: v["value"] for k, v in json.loads(raw).items()}


def save(name, data):
    EVID.mkdir(exist_ok=True)
    p = EVID / name
    p.write_text(data if isinstance(data, str) else json.dumps(data, indent=2, default=str), encoding="utf-8")
    return p


def check(label, ok, detail=""):
    (PASS if ok else FAIL).append(label)
    print(f"  {'PASS' if ok else 'FAIL'}  {label}{(' · ' + detail) if detail else ''}")


def utc():
    return datetime.now(timezone.utc)


class Lab:
    def __init__(self):
        self.o = outputs()
        r = self.o["region"]
        cfg = Config(read_timeout=360, retries={"max_attempts": 2})
        self.ec2, self.ssm_c = boto3.client("ec2", region_name=r), boto3.client("ssm", region_name=r)
        self.lam, self.logs = boto3.client("lambda", region_name=r, config=cfg), boto3.client("logs", region_name=r)
        self.region = r

    # ------------------------------------------------------------ helpers
    def ssm(self, commands, timeout=90):
        cid = self.ssm_c.send_command(InstanceIds=[self.o["router_instance_id"]], DocumentName="AWS-RunShellScript",
                                      Parameters={"commands": commands})["Command"]["CommandId"]
        for _ in range(timeout):
            time.sleep(1)
            try:
                inv = self.ssm_c.get_command_invocation(CommandId=cid, InstanceId=self.o["router_instance_id"])
            except self.ssm_c.exceptions.InvocationDoesNotExist:
                continue
            if inv["Status"] not in ("Pending", "InProgress", "Delayed"):
                return inv["StandardOutputContent"] + inv["StandardErrorContent"]
        return "(timed out waiting for the router)"

    def invoke(self, fn, payload):
        r = self.lam.invoke(FunctionName=fn, Payload=json.dumps(payload).encode())
        body = json.loads(r["Payload"].read() or b"null")
        if r.get("FunctionError"):
            raise RuntimeError(f"{fn}: {body}")
        return body

    def telemetry(self):
        v = self.ec2.describe_vpn_connections(VpnConnectionIds=[self.o["vpn_connection_id"]])["VpnConnections"][0]
        return [{"tunnel": 1 if t["OutsideIpAddress"] == self.o["tunnel1_address"] else 2, "status": t["Status"],
                 "routes": t.get("AcceptedRouteCount"), "message": t.get("StatusMessage", ""),
                 "changed": t.get("LastStatusChange")} for t in v["VgwTelemetry"]]

    def vpn_logs(self, start, end):
        ev, kw = [], dict(logGroupName=self.o["vpn_log_group"], startTime=int(start.timestamp() * 1000),
                          endTime=int(end.timestamp() * 1000))
        for page in self.logs.get_paginator("filter_log_events").paginate(**kw):
            ev += [{"id": e["eventId"], "t": datetime.fromtimestamp(e["timestamp"] / 1000, timezone.utc).isoformat(),
                    "stream": e["logStreamName"], "message": e["message"]} for e in page["events"]]
        return ev

    # ------------------------------------------------------------ verify
    def verify(self):
        o = self.o
        print("== Phase 1 · The VPN path")
        tel = self.telemetry()
        save("B-vpn-tunnels.json", tel)
        up = [t for t in tel if t["status"] == "UP"]
        check("B both tunnels UP with BGP routes accepted", len(up) == 2 and all((t["routes"] or 0) > 0 for t in up),
              ", ".join(f"tunnel {t['tunnel']} {t['status']} {t['routes']} route(s)" for t in sorted(tel, key=lambda x: x["tunnel"])))

        routes = self.ec2.search_transit_gateway_routes(TransitGatewayRouteTableId=o["tgw_route_table_id"],
                                                        Filters=[{"Name": "route-search.exact-match", "Values": [o["dc_cidr"]]}])["Routes"]
        bgp = self.ssm([f"vtysh -c 'show ip bgp summary' -c 'show ip bgp 10.40.0.0/16' "
                        f"-c 'show ip bgp neighbors {o['tunnel1_aws_inside']} advertised-routes' "
                        f"-c 'show ip bgp neighbors {o['tunnel2_aws_inside']} advertised-routes'"])
        save("C-tgw-route.json", routes)
        save("C-router-bgp.txt", bgp)
        vpn_route = any(a.get("ResourceType") == "vpn" for r in routes for a in r.get("TransitGatewayAttachments", []))
        check("C transit gateway reaches the data centre through the VPN", vpn_route, f"{o['dc_cidr']} -> vpn attachment")
        prepend = f"{o['tunnel2_aws_inside']}" in bgp and "65010 65010 65010" in bgp.replace("  ", " ")
        check("C tunnel 2 advertises a longer AS path (tunnel 1 preferred)", prepend)

        print("== Phase 3 · Hybrid DNS")
        d = self.invoke(o["reader_function"], {"mode": "once"})
        save("D-archive-from-aws.json", d)
        check("D archive.halcyon.internal resolves from AWS and the record reads", d.get("ok") and "172.16.1.10" in d.get("answer", []),
              f"{d.get('answer')} · {d.get('claim')} in {d.get('ms')} ms")
        dig = self.ssm(["dig +short @172.16.1.10 claims-api.aws.halcyon.internal", "tail -n 5 /var/log/dnsmasq.log"])
        save("D-aws-name-from-datacentre.txt", dig)
        check("D the data centre resolves an AWS name through the inbound endpoint", "10.40.10.100" in dig)

        found = []
        for _ in range(18):  # query logs land within a few minutes
            found = self.logs.filter_log_events(logGroupName=o["dns_log_group"], filterPattern='"archive.halcyon.internal"',
                                                startTime=int((time.time() - 3600) * 1000), limit=5).get("events", [])
            if found:
                break
            time.sleep(10)
        save("E-query-log.json", [json.loads(e["message"]) for e in found])
        check("E Resolver query log line for the archive name", bool(found))

        print("== Phase 4 · One DNS setup (Route 53 Profile)")
        if o["profile_id"]:
            p53 = boto3.client("route53profiles", region_name=self.region)
            assoc = p53.list_profile_associations(ProfileId=o["profile_id"])["ProfileAssociations"]
            res = p53.list_profile_resource_associations(ProfileId=o["profile_id"])["ProfileResourceAssociations"]
            ram = boto3.client("ram", region_name=self.region).list_resources(resourceOwner="SELF",
                                                                                resourceShareArns=[o["profile_share_arn"]])["resources"]
            dev = self.invoke(o["dev_check_function"], {"mode": "resolve", "names": ["archive.halcyon.internal", "claims-api.aws.halcyon.internal"]})
            save("F-profile.json", {"associations": assoc, "resources": res, "ram_share": ram, "dev_vpc_lookup": dev})
            a = dev["answers"]
            check("F dev VPC (no rule, no route) resolves both names through the Profile",
                  a.get("archive.halcyon.internal") == ["172.16.1.10"] and a.get("claims-api.aws.halcyon.internal") == ["10.40.10.100"], json.dumps(a))
            check("F Profile is in a RAM share", bool(ram), f"{len(res)} resources in the Profile")
        else:
            print("  SKIP  F (enable_profile = false)")

        print("== Phase 2 · Direct Connect (configuration)")
        if o["dx_gateway_id"]:
            dx = boto3.client("directconnect", region_name=self.region)
            a = dx.describe_direct_connect_gateway_associations(directConnectGatewayId=o["dx_gateway_id"])["directConnectGatewayAssociations"]
            save("A-dx-gateway-association.json", a)
            check("A Direct Connect gateway associated with the transit gateway",
                  any(x["associationState"] == "associated" for x in a),
                  ", ".join(p["cidr"] for x in a for p in x.get("allowedPrefixesToDirectConnectGateway", [])))
        else:
            print("  SKIP  A (enable_dx_resources = false)")

        print("== Phase 6 · The archive in the AI")
        if o["sync_function"]:
            s = self.invoke(o["sync_function"], {})
            save("G-archive-sync.json", s)
            check("G archive documents copied over the link into S3", len(s.get("copied", [])) >= 3,
                  ", ".join(c["key"] for c in s.get("copied", [])))
            if o["knowledge_base_id"]:
                self.kb_check()
        print(f"\n{len(PASS)} passed, {len(FAIL)} failed · evidence in {EVID}")
        return not FAIL

    def kb_check(self):
        o, ag = self.o, boto3.client("bedrock-agent", region_name=self.region)
        try:
            job = ag.start_ingestion_job(knowledgeBaseId=o["knowledge_base_id"], dataSourceId=o["data_source_id"])["ingestionJob"]
        except Exception as e:  # no Bedrock model quota in the account: ingestion can't embed the documents
            save("G-ingestion.json", {"error": str(e)})
            check("G Knowledge Base ingestion (needs Bedrock model quota)", False, str(e)[:160])
            return
        for _ in range(60):
            job = ag.get_ingestion_job(knowledgeBaseId=o["knowledge_base_id"], dataSourceId=o["data_source_id"],
                                       ingestionJobId=job["ingestionJobId"])["ingestionJob"]
            if job["status"] in ("COMPLETE", "FAILED", "STOPPED"):
                break
            time.sleep(5)
        save("G-ingestion.json", job)
        if job["status"] != "COMPLETE":
            check("G Knowledge Base ingestion", False, f"{job['status']}: {job.get('failureReasons')}")
            return
        rt = boto3.client("bedrock-agent-runtime", region_name=self.region)
        try:
            r = rt.retrieve(knowledgeBaseId=o["knowledge_base_id"],
                            retrievalQuery={"text": "Is water through a hail-damaged roof covered as flood?"})
            save("G-retrieve.json", r["retrievalResults"])
            check("G Knowledge Base cites an archive document", bool(r["retrievalResults"]),
                  r["retrievalResults"][0]["location"]["s3Location"]["uri"] if r["retrievalResults"] else "")
        except Exception as e:
            check("G Knowledge Base retrieve", False, str(e)[:200])

    # ------------------------------------------------------------ failover
    def failover(self, seconds=150, cut_at=20):
        o = self.o
        print(f"== Stress test: reader runs {seconds}s; tunnel 1 is cut at +{cut_at}s (both directions dropped on the router)")
        tel0 = self.telemetry()
        if sum(t["status"] == "UP" for t in tel0) != 2:
            print("  both tunnels must be UP first:", tel0)
            return False
        box, snaps = {}, []
        th = threading.Thread(target=lambda: box.update(r=self.invoke(o["reader_function"], {"mode": "loop", "seconds": seconds})))
        start = utc()
        th.start()
        time.sleep(cut_at)
        t1 = o["tunnel1_address"]
        cut_time = utc()
        self.ssm([f"iptables -I INPUT -s {t1} -j DROP", f"iptables -I OUTPUT -d {t1} -j DROP"], timeout=30)
        print(f"  {cut_time.isoformat(timespec='seconds')}  tunnel 1 cut (router drops all traffic to and from {t1})")
        while th.is_alive():
            snaps.append({"t": utc().isoformat(timespec="seconds"), "tunnels": self.telemetry()})
            time.sleep(5)
        th.join()
        bgp = self.ssm(["vtysh -c 'show ip bgp summary' -c 'show ip bgp 10.40.0.0/16'", "swanctl --list-sas --raw | head -c 1500"])
        restore = utc()
        self.ssm([f"iptables -D INPUT -s {t1} -j DROP", f"iptables -D OUTPUT -d {t1} -j DROP"], timeout=30)
        print(f"  {restore.isoformat(timespec='seconds')}  tunnel 1 restored")
        time.sleep(60)  # let tunnel logs arrive
        raw = {"start": start.isoformat(), "cut": cut_time.isoformat(), "restored": restore.isoformat(),
               "tunnel1_outside": t1, "reader": box.get("r"), "telemetry": snaps, "router_during_cut": bgp,
               "vpn_logs": self.vpn_logs(start, utc())}
        p = save("H-failover-raw.json", raw)
        r = box.get("r") or {}
        print(f"  reader: {r.get('reads')} reads, {r.get('ok')} ok, {r.get('failed')} failed · raw evidence {p}")
        return True


if __name__ == "__main__":
    cmd = sys.argv[1] if len(sys.argv) > 1 else "verify"
    lab = Lab()
    ok = lab.verify() if cmd == "verify" else lab.failover() if cmd == "failover" else None
    sys.exit(0 if ok else 1)
