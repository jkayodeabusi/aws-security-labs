"""Runs the TRK2.09 lab from your computer.
  ready                  is everything up, in both Regions? Send 40 claims and see who answers
  gameday zone           cut one zone off from the database, watch it hurt, and shift the traffic away
  gameday region         kill every server in the main Region, run the recovery plan, and measure RTO and RPO
  gameday copy           stop the copy to the other Region, then lose the Region: what did we lose?
  back                   move the customers home again, with the plan
  plan                   what ARC says about the recovery plan before you need it
  score                  let Resilience Hub compare the design with what the regulator signed
  ask                    one question to the assistant while the models are throttled
  aurora                 switch the Aurora database to the other Region and back (enable_aurora_global)
  drs agent|status|drill   the old server: install the agent, watch the copy, start a drill (enable_drs)
  price                  pilot light, warm standby and active-active: a month of each
  stop                   the red button: stop every running experiment
  cleanup                remove what the runs created. Then: terraform -chdir=terraform destroy"""
import json, random, socket, struct, subprocess, sys, threading, time, urllib.error, urllib.request, uuid
from collections import Counter
from concurrent.futures import ThreadPoolExecutor
from datetime import datetime, timedelta, timezone
from pathlib import Path
import boto3
from botocore.exceptions import ClientError

ROOT = Path(__file__).resolve().parents[1]
OUT = {k: v["value"] for k, v in json.loads(subprocess.check_output(["terraform", f"-chdir={ROOT / 'terraform'}", "output", "-json"])).items()}
NAME, HOME, AWAY = OUT["name"], OUT["primary"], OUT["standby"]
c = lambda service, region=HOME: boto3.client(service, region_name=region)
clock = lambda t=None: datetime.fromtimestamp(t or time.time()).strftime("%H:%M:%S")


def say(*a):
    print(" ", *a, flush=True)


NS = socket.gethostbyname(OUT["name_server"])


def where():
    """Ask the zone's own name server, the way a resolver would. Returns the addresses customers get now."""
    q = struct.pack(">HHHHHH", random.randrange(65536), 0, 1, 0, 0, 0) + b"".join(bytes([len(x)]) + x.encode() for x in OUT["record"].split(".")) + b"\0\0\1\0\1"
    with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as s:
        s.settimeout(2); s.sendto(q, (NS, 53)); r = s.recv(1500)
    n, i, ips = struct.unpack(">H", r[6:8])[0], len(q), []
    for _ in range(n):
        i += 2; t, _, _, l = struct.unpack(">HHIH", r[i:i + 10]); i += 10
        if t == 1: ips.append(socket.inet_ntoa(r[i:i + 4]))
        i += l
    return ips


def call(host, path, body=None, timeout=4):
    r = urllib.request.Request(f"http://{host}{path}", json.dumps(body).encode() if body else None, {"Content-Type": "application/json"})
    try:
        with urllib.request.urlopen(r, timeout=timeout) as x: return x.status, json.loads(x.read())
    except urllib.error.HTTPError as e:
        try: return e.code, json.loads(e.read())
        except Exception: return e.code, {}
    except Exception as e:
        return 0, {"error": type(e).__name__}


class Customers:
    """Sends one claim every quarter of a second to whatever address DNS gives, and remembers every answer."""
    def __init__(self):
        self.run, self.log, self.on, self.ips = uuid.uuid4().hex[:6], [], True, where()
        self.pool = ThreadPoolExecutor(24)
        for f in (self.dns, self.send): threading.Thread(target=f, daemon=True).start()

    def dns(self):
        while self.on:
            try: self.ips = where() or self.ips
            except OSError: pass
            time.sleep(1)

    def send(self):
        n = 0
        while self.on:
            n += 1; self.pool.submit(self.one, n); time.sleep(0.25)

    def one(self, n):
        t = time.time(); code, r = call(random.choice(self.ips), "/claim", {"id": f"{self.run}-{n:05d}", "note": "game day"})
        self.log.append((t, code == 200, r.get("region"), r.get("zone"), f"{self.run}-{n:05d}"))

    def last(self, seconds=10):
        now = time.time(); x = [r for r in self.log if now - seconds - 4 < r[0] < now - 4] or self.log[-10:]
        return x, sum(not r[1] for r in x) / max(len(x), 1)

    def line(self, text=""):
        x, bad = self.last(); z = Counter(r[3] or "no answer" for r in x if r[1])
        say(f"{clock()}  failed {bad:4.0%}   {', '.join(f'{k} {v}' for k, v in sorted(z.items())) or 'nobody answers'}   {text}")
        return bad

    def stop(self):
        self.on = False; time.sleep(4.5); self.log.sort(); return self.log


def zone_names():
    r = c("ec2").describe_availability_zones(ZoneNames=OUT["regions"][HOME]["zones"])["AvailabilityZones"]
    return {z["ZoneName"]: z["ZoneId"] for z in r}


def start(name):
    e = c("fis").start_experiment(experimentTemplateId=OUT["experiments"][name], tags={"Name": f"{NAME}-{name}"})["experiment"]["id"]
    say(f"{clock()}  FIS experiment '{name}' started")
    return e


def running(e, seconds=90):
    for _ in range(seconds // 3):
        x = c("fis").get_experiment(id=e)["experiment"]
        if x["state"]["status"] not in ("pending", "initiating") or x["state"]["status"] == "failed": break
        time.sleep(3)
    if x["state"]["status"] in ("failed", "stopped"): sys.exit(f"  experiment {x['state']['status']}: {x['state'].get('reason')} {[a['state'] for a in x['actions'].values()]}")
    return x


def ready():
    for r, o in OUT["regions"].items():
        h = c("elbv2", r).describe_target_health(TargetGroupArn=o["tg"])["TargetHealthDescriptions"]
        say(f"{r}: {sum(x['TargetHealth']['State'] == 'healthy' for x in h)} of {len(h)} servers healthy")
        say("   40 claims:", dict(sorted(Counter((lambda s, b: b.get("zone") if s == 200 else f"failed {s}")(*call(o["dns"], "/claim", {"id": f"hello-{i}"})) for i in range(40)).items())))
    ips = where(); home = {i[4][0] for i in socket.getaddrinfo(OUT["regions"][HOME]["dns"], 80)}
    say(f"{OUT['record']} sends customers to {HOME if set(ips) & home else AWAY}")


def gameday(what):
    {"zone": zone, "region": region, "copy": copy}[what]()


def zone():
    zs, z = zone_names(), OUT["regions"][HOME]["zones"][0]
    lb = OUT["regions"][HOME]["lb"]; cu = Customers(); time.sleep(12); cu.line("before")
    e = start("zone"); running(e); t0 = time.time(); say(f"{clock()}  {z} can't reach the database any more")
    hurt = None
    while time.time() - t0 < 100:
        time.sleep(10); bad = cu.line()
        h = c("elbv2").describe_target_health(TargetGroupArn=OUT["regions"][HOME]["tg"])["TargetHealthDescriptions"]
        if bad > 0.1 and not hurt:
            hurt = time.time(); say(f"          the load balancer still says: {sum(x['TargetHealth']['State'] == 'healthy' for x in h)} of {len(h)} healthy")
        if hurt and time.time() - hurt > 25: break
    s = c("arc-zonal-shift").start_zonal_shift(resourceIdentifier=lb, awayFrom=zs[z], expiresIn="30m", comment="Game day: this zone fails")
    t1 = time.time(); say(f"{clock()}  zonal shift: away from {z} ({zs[z]}), for 30 minutes at most")
    while time.time() - t1 < 200:
        time.sleep(10)
        if cu.line() == 0 and time.time() - t1 > 40: break
    time.sleep(12); cu.line("steady"); log = cu.stop()
    bad = [r for r in log if not r[1]]
    say(f"customers felt it for {bad[-1][0] - bad[0][0]:.0f} s: {len(bad)} of {len(log)} claims failed. The last failure was {bad[-1][0] - t1:.0f} s after the shift")
    c("fis").stop_experiment(id=e); say(f"{clock()}  experiment stopped, the zone is back"); time.sleep(20)
    c("arc-zonal-shift").cancel_zonal_shift(zonalShiftId=s["zonalShiftId"]); say(f"{clock()}  shift cancelled")


def execute(target, mode, via):
    s = c("arc-region-switch", via)
    x = s.start_plan_execution(planArn=OUT["plan"], targetRegion=target, action="activate", mode=mode, comment="Game day")["executionId"]
    return s, x


def follow(s, x, cu=None, limit=900):
    seen, t = {}, time.time()
    while time.time() - t < limit:
        e = s.get_plan_execution(planArn=OUT["plan"], executionId=x)
        for st in e["stepStates"]:
            if seen.get(st["name"]) != st["status"] and st["status"] != "notStarted":
                took = f" after {(st['endTime'] - st['startTime']).total_seconds():.0f} s" if st.get("endTime") and st.get("startTime") else ""
                say(f"{clock()}  plan step '{st['name']}': {st['status']}{took}")
            seen[st["name"]] = st["status"]
        if e["executionState"] not in ("inProgress", "pending"): break
        if cu: cu.line()
        time.sleep(10)
    say(f"{clock()}  plan: {e['executionState']}")
    return e


def saved(run, region):
    p = c("dynamodb", region).get_paginator("scan").paginate(TableName=NAME, FilterExpression="begins_with(id, :r)", ExpressionAttributeValues={":r": {"S": run}}, ProjectionExpression="id")
    return {i["id"]["S"] for pg in p for i in pg["Items"]}


def verdict(cu, t0, cut):
    log = cu.stop(); ok_home = [r for r in log if r[1] and r[2] == HOME]; back = [r for r in log if r[1] and r[2] == AWAY]
    if not back: sys.exit("  nobody in the standby Region answered")
    rto = back[0][0] - ok_home[-1][0]; have = saved(cu.run, AWAY); lost = [r for r in ok_home if r[4] not in have]
    say(f"last claim saved in {HOME}: {clock(ok_home[-1][0])} · first one in {AWAY}: {clock(back[0][0])}")
    say(f"RTO  {rto:.0f} s = {rto / 60:.1f} minutes. Signed: 15 minutes. {'MET' if rto < 900 else 'MISSED'}")
    age = ok_home[-1][0] - min((r[0] for r in lost), default=ok_home[-1][0])
    say(f"RPO  {len(lost)} of {len(ok_home)} claims that we said yes to aren't in {AWAY}: {age:.0f} s of work. Signed: 1 minute. {'MET' if age < 60 else 'MISSED'}")


def region():
    cu = Customers(); time.sleep(12); cu.line("before")
    e = start("region"); running(e); t0 = time.time(); say(f"{clock()}  every server in {HOME} gets terminated, and no new ones start")
    while cu.line() < 0.95 and time.time() - t0 < 180: time.sleep(8)
    say(f"{clock()}  a person decides: we go. The plan runs from {AWAY}, because {HOME} may not answer")
    s, x = execute(AWAY, "ungraceful", AWAY); follow(s, x, cu)
    t = time.time()
    while time.time() - t < 150 and cu.line() > 0: time.sleep(8)
    time.sleep(10); cu.line("steady"); verdict(cu, t0, None)
    say("the main Region is still broken until the experiment ends (20 minutes). Then: lab.py back")


def copy():
    e = start("copy"); running(e); say(f"{clock()}  the copy is paused. Everything looks fine:")
    cu = Customers(); t0 = time.time()
    for _ in range(9): time.sleep(10); cu.line()
    log = cu.stop(); ok = [r for r in log if r[1]]; have = saved(cu.run, AWAY); lost = [r for r in ok if r[4] not in have]
    say(f"if {HOME} died now: {len(lost)} of {len(ok)} saved claims are missing in {AWAY}. That's {ok[-1][0] - lost[0][0] if lost else 0:.0f} s of work. Signed: 60 s. {'MISSED' if lost and ok[-1][0] - lost[0][0] > 60 else 'MET'}")
    c("fis").stop_experiment(id=e); t = time.time(); say(f"{clock()}  the copy runs again")
    while time.time() - t < 300:
        if not {r[4] for r in ok} - saved(cu.run, AWAY): break
        time.sleep(3)
    say(f"{clock()}  all {len(ok)} claims arrived in {AWAY}, {time.time() - t:.0f} s later")
    time.sleep(100)  # CloudWatch is a minute or two behind
    m = c("cloudwatch").get_metric_statistics(Namespace="AWS/DynamoDB", MetricName="ReplicationLatency", Dimensions=[{"Name": "TableName", "Value": NAME}, {"Name": "ReceivingRegion", "Value": AWAY}], StartTime=datetime.fromtimestamp(t0 - 60, timezone.utc), EndTime=datetime.now(timezone.utc), Period=60, Statistics=["Maximum"])["Datapoints"]
    got = {clock(x["Timestamp"].timestamp())[:5]: f"{x['Maximum'] / 1000:.1f} s" for x in m}
    say("what the metric ReplicationLatency said, minute by minute:")
    for k in range(int((time.time() - t0) // 60)): y = clock(t0 + 60 * k)[:5]; say(f"  {y}  {got.get(y, '- no number')}")


def back():
    h = c("elbv2").describe_target_health(TargetGroupArn=OUT["regions"][HOME]["tg"])["TargetHealthDescriptions"]
    n = sum(x["TargetHealth"]["State"] == "healthy" for x in h); say(f"{HOME}: {n} servers healthy")
    if n < 3: sys.exit("  wait until the experiment is over and three servers are back")
    cu = Customers(); time.sleep(10); cu.line("before"); s, x = execute(HOME, "graceful", HOME); follow(s, x, cu)
    for _ in range(9): time.sleep(10); cu.line()
    log = cu.stop(); bad = sum(not r[1] for r in log); say(f"moving home: {bad} of {len(log)} claims failed")
    c("autoscaling", AWAY).update_auto_scaling_group(AutoScalingGroupName=OUT["regions"][AWAY]["asg"], MinSize=1, DesiredCapacity=1); say(f"{AWAY} is back to one server")


def plan():
    for r in (HOME, AWAY):
        s = c("arc-region-switch", r); e = s.get_plan_evaluation_status(planArn=OUT["plan"])
        say(f"checked from {r}: {e.get('evaluationState')} at {clock(e['lastEvaluationTime'].timestamp()) if e.get('lastEvaluationTime') else '-'}")
        for w in e.get("warnings", []):
            if w["warningStatus"] == "active": say("   ", w.get("stepName", ""), "·", w["warningMessage"][:230])
    p = c("arc-region-switch").get_plan(arn=OUT["plan"])["plan"]
    for w in p["workflows"]:
        say(f"to make {w['workflowTargetRegion']} active: " + " → ".join(f"{x['name']} ({x['executionBlockType']})" for x in w["steps"]))


def score():
    r = c("resiliencehub"); apps = [a for a in r.list_apps()["appSummaries"] if a["name"] == NAME]
    arn = apps[0]["appArn"] if apps else r.create_app(name=NAME, policyArn=OUT["policy"], description="Claims service", assessmentSchedule="Disabled")["app"]["appArn"]
    if not apps:
        r.import_resources_to_draft_app_version(appArn=arn, sourceArns=list(OUT["groups"].values()), importStrategy="ReplaceAll")
        while (x := r.describe_draft_app_version_resources_import_status(appArn=arn))["status"] in ("Pending", "InProgress"): time.sleep(3)
        say("import:", x["status"], x.get("errorMessage", ""))
        # A resource group can't hold an Auto Scaling group, so we add the servers by hand
        r.create_app_version_app_component(appArn=arn, name="servers", id="servers", type="AWS::ResilienceHub::ComputeAppComponent")
        for region in (HOME, AWAY):
            r.create_app_version_resource(appArn=arn, resourceName=f"servers-{region}", logicalResourceId={"identifier": f"servers-{region}"}, physicalResourceId=OUT["regions"][region]["asg"], resourceType="AWS::AutoScaling::AutoScalingGroup", appComponents=["servers"], awsRegion=region, awsAccountId=c("sts").get_caller_identity()["Account"])
        r.publish_app_version(appArn=arn)
    a = r.start_app_assessment(appArn=arn, appVersion="release", assessmentName=f"run-{int(time.time())}")["assessment"]["assessmentArn"]
    while (x := r.describe_app_assessment(assessmentArn=a)["assessment"])["assessmentStatus"] in ("Pending", "InProgress"): time.sleep(5)
    say(f"{x['assessmentStatus']} · {x.get('complianceStatus')} · resiliency score {x.get('resiliencyScore', {}).get('score', 0) * 100:.0f} of 100 {x.get('message', '')}")
    for k, v in x.get("compliance", {}).items():
        t = lambda s: "never" if s is None or s > 1e8 else f"{s} s"
        say(f"  {k:<9} {v['complianceStatus']:<15} RTO {t(v.get('currentRtoInSecs')):>9} · RPO {t(v.get('currentRpoInSecs')):>9}   {v.get('message', '')[:90]}")
    for y in r.list_app_component_compliances(assessmentArn=a)["componentCompliances"]:
        v = y["compliance"].get("Region", {}); say(f"  Region, {y['appComponentName'][:52]}: {v.get('complianceStatus')}, {v.get('currentRtoInSecs')} s. {v.get('rtoDescription', '')[:230]}")
    p = x.get("resiliencyScore", {}).get("componentScore", {})
    say("  points: " + ", ".join(f"{k} {v['score'] * 100:.0f} of {v['possibleScore'] * 100:.0f}" for k, v in p.items()))


def ask():
    s, r = call(OUT["regions"][HOME]["dns"], "/ask?q=Is+my+claim+safe", timeout=20)
    for t in r.get("tried", []): say("tried", t)
    say(f"HTTP {s} · {r.get('answer')}  (from: {r.get('from')})")


def sql(region, text):
    a = OUT["aurora"]; sm = c("secretsmanager", region).list_secrets(Filters=[{"Key": "name", "Values": [NAME]}])["SecretList"][0]["ARN"]
    return c("rds-data", region).execute_statement(resourceArn=a["clusters"][region], secretArn=sm, database="claims", sql=text).get("records")


def aurora():
    a = OUT["aurora"] or sys.exit("  set enable_aurora_global = true first"); g = a["global"]
    writer = lambda: next(m["DBClusterArn"].split(":")[3] for m in c("rds").describe_global_clusters(GlobalClusterIdentifier=g)["GlobalClusters"][0]["GlobalClusterMembers"] if m["IsWriter"])
    here = writer(); there = AWAY if here == HOME else HOME
    sql(here, "create table if not exists claims (id serial primary key, at timestamptz default now())")
    for _ in range(5): sql(here, "insert into claims default values")
    say(f"the writer is in {here}, with {sql(here, 'select count(*) from claims')[0][0]['longValue']} claims")
    lag = c("cloudwatch", there).get_metric_statistics(Namespace="AWS/RDS", MetricName="AuroraGlobalDBReplicationLag", Dimensions=[{"Name": "DBClusterIdentifier", "Value": a["clusters"][there].split(":")[-1]}], StartTime=datetime.now(timezone.utc) - timedelta(minutes=10), EndTime=datetime.now(timezone.utc), Period=60, Statistics=["Maximum"])["Datapoints"]
    say(f"the copy is at most {max((x['Maximum'] for x in lag), default=0):.0f} ms behind")
    t = time.time(); c("rds", there).switchover_global_cluster(GlobalClusterIdentifier=g, TargetDbClusterIdentifier=a["clusters"][there]); say(f"{clock()}  switchover to {there}")
    while time.time() - t < 900:
        try:
            if writer() == there: sql(there, "insert into claims default values"); break
        except ClientError: pass
        time.sleep(3)
    say(f"{clock()}  {there} takes writes after {time.time() - t:.0f} s, with {sql(there, 'select count(*) from claims')[0][0]['longValue']} claims")


def drs(what="status"):
    d = c("drs", AWAY)
    if what == "agent":
        u = f"https://aws-elastic-disaster-recovery-{AWAY}.s3.{AWAY}.amazonaws.com/latest/linux/aws-replication-installer-init"
        s = c("ssm"); i = s.send_command(InstanceIds=[OUT["old_server"]], DocumentName="AWS-RunShellScript", Parameters={"commands": [f"rm -rf /tmp/*; cd /var/tmp && export TMPDIR=/var/tmp && curl -sSo installer {u} && chmod +x installer && ./installer --region {AWAY} --no-prompt 2>&1 | tail -n 25"], "executionTimeout": ["900"]})["Command"]["CommandId"]
        time.sleep(5)
        while (x := s.get_command_invocation(CommandId=i, InstanceId=OUT["old_server"]))["Status"] in ("Pending", "InProgress", "Delayed"): time.sleep(5)
        say(x["Status"], x["StandardOutputContent"][-1500:], x["StandardErrorContent"][-500:]); return
    ss = [x for x in d.describe_source_servers()["items"] if x["sourceProperties"].get("identificationHints", {}).get("awsInstanceID") == OUT["old_server"]]
    if not ss: sys.exit("  no server yet: lab.py drs agent")
    x = ss[0]; i = x["dataReplicationInfo"]
    say(f"old server: {i['dataReplicationState']} · lag {i.get('lagDuration', '-')} · snapshots {'yes' if i.get('replicatedDisks') and x.get('lifeCycle', {}).get('firstByteDateTime') else 'not yet'}")
    for y in i.get("dataReplicationInitiation", {}).get("steps", []): say("   ", y["name"], y["status"])
    if what == "drill":
        t = time.time(); j = d.start_recovery(sourceServers=[{"sourceServerID": x["sourceServerID"]}], isDrill=True)["job"]["jobID"]; say(f"{clock()}  drill started")
        while (y := d.describe_jobs(filters={"jobIDs": [j]})["items"][0])["status"] != "COMPLETED": time.sleep(15)
        for l in reversed(d.describe_job_log_items(jobID=j)["items"]): say("   ", clock(datetime.fromisoformat(l["logDateTime"].replace("Z", "+00:00")).timestamp()), l["event"])
        say(f"{clock()}  {y['participatingServers'][0]['launchStatus']} after {(time.time() - t) / 60:.1f} minutes")


def price():
    """List prices per month. One server stands for the whole fleet: the shape matters, not the total."""
    h = 730; srv, alb, plan_, wr, wrg = 0.0084 * h + 0.64, 0.0225 * h, 70.0, 0.625, 0.625
    for n, away, note in (("pilot light", 0, "data only. Servers start when you need them: minutes, if there are any to get"), ("warm standby", 1, "one server awake, the plan grows it"), ("active-active", 3, "both Regions work all day. Nothing to start")):
        total = (3 + away) * srv + 2 * alb + plan_ + 10 * (wr + wrg)
        say(f"{n:<14} ${total:7.2f}   servers 3 + {away} · {note}")
    say("same for all three: two load balancers, a global table with 10 million claims, one recovery plan")


def stop():
    c("cloudwatch").put_metric_data(Namespace="Halcyon/GameDay", MetricData=[{"MetricName": "Stop", "Value": 1, "StorageResolution": 1}])
    say(f"{clock()}  red button pressed")
    for _ in range(20):
        time.sleep(5); r = [e for e in c("fis").list_experiments()["experiments"] if e["state"]["status"] in ("running", "stopping", "initiating")]
        if not r: break
    say(f"{clock()}  experiments still running: {len(r)}")


def drs_cleanup(server):
    d = c("drs", AWAY)
    mine = [x["sourceServerID"] for x in d.describe_source_servers()["items"] if x["sourceProperties"].get("identificationHints", {}).get("awsInstanceID") == server]
    ri = [x["recoveryInstanceID"] for x in d.describe_recovery_instances()["items"] if x.get("sourceServerID") in mine]
    if ri: d.terminate_recovery_instances(recoveryInstanceIDs=ri); say("terminated", len(ri), "drill server")
    for _ in range(40):  # AWS won't let go of the old server while its drill server still exists
        if not [x for x in d.describe_recovery_instances()["items"] if x["recoveryInstanceID"] in ri]: break
        time.sleep(15)
    for x in d.describe_source_servers()["items"]:
        if x["sourceProperties"].get("identificationHints", {}).get("awsInstanceID") == server:
            d.disconnect_source_server(sourceServerID=x["sourceServerID"]); d.delete_source_server(sourceServerID=x["sourceServerID"]); say("removed the old server from Elastic Disaster Recovery")
    if not d.describe_source_servers()["items"]:  # nobody else uses the service here: take away what switching it on made
        e = c("ec2", AWAY); tag = [{"Name": "tag-key", "Values": ["AWSElasticDisasterRecoveryManaged"]}]
        for _ in range(40):
            left = [i["InstanceId"] for r in e.describe_instances(Filters=tag + [{"Name": "instance-state-name", "Values": ["pending", "running", "shutting-down", "stopping", "stopped"]}])["Reservations"] for i in r["Instances"]]
            if not left: break
            time.sleep(15)
        say("replication servers left:", left)
        for s in e.describe_snapshots(OwnerIds=["self"], Filters=tag)["Snapshots"]: e.delete_snapshot(SnapshotId=s["SnapshotId"]); say("deleted", s["SnapshotId"])
        for v in e.describe_volumes(Filters=tag + [{"Name": "status", "Values": ["available"]}])["Volumes"]: e.delete_volume(VolumeId=v["VolumeId"]); say("deleted", v["VolumeId"])
        vpcs = [v["VpcId"] for v in e.describe_vpcs(Filters=[{"Name": "tag:Episode", "Values": ["AWS-TRK2.09"]}])["Vpcs"]]
        for g in e.describe_security_groups(Filters=tag + [{"Name": "vpc-id", "Values": vpcs}])["SecurityGroups"] if vpcs else []: e.delete_security_group(GroupId=g["GroupId"]); say("deleted security group", g["GroupId"])  # made by the service, and it holds the VPC
        for j in d.describe_jobs()["items"]: d.delete_job(jobID=j["jobID"]); say("deleted job record", j["jobID"])  # destroy can't delete the template while these exist
        m = c("iam")
        for n in ("ConversionServer", "RecoveryInstance", "RecoveryInstanceWithLaunchActions", "ReplicationServer"):
            n = f"AWSElasticDisasterRecovery{n}Role"
            try: m.remove_role_from_instance_profile(InstanceProfileName=n, RoleName=n)
            except m.exceptions.NoSuchEntityException: pass
            try: m.delete_instance_profile(InstanceProfileName=n); say("deleted instance profile", n)
            except m.exceptions.NoSuchEntityException: pass


def cleanup():
    f = c("fis")
    for e in f.list_experiments()["experiments"]:
        if e["state"]["status"] in ("running", "initiating"): f.stop_experiment(id=e["id"]); say("stopped", e["id"])
    r = c("resiliencehub")
    for a in r.list_apps()["appSummaries"]:
        if a["name"] == NAME: r.delete_app(appArn=a["appArn"], forceDelete=True); say("deleted Resilience Hub app")
    z = c("arc-zonal-shift")
    for s in z.list_zonal_shifts(status="ACTIVE")["items"]:
        if NAME in s["resourceIdentifier"]: z.cancel_zonal_shift(zonalShiftId=s["zonalShiftId"]); say("cancelled a zonal shift")
    if OUT.get("old_server"): drs_cleanup(OUT["old_server"])
    if OUT.get("aurora"): say("if the Aurora writer is in the standby Region, run 'aurora' once more before destroy")
    say("now: terraform -chdir=terraform destroy")


if __name__ == "__main__":
    cmds = {f.__name__: f for f in (ready, gameday, back, plan, score, ask, aurora, drs, price, stop, cleanup)}
    if len(sys.argv) < 2 or sys.argv[1] not in cmds:
        sys.exit(__doc__)
    cmds[sys.argv[1]](*sys.argv[2:])
