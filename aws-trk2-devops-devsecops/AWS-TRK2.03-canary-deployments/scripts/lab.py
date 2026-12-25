"""AWS-TRK2.03 lab driver: releases a version to one runtime, sends customer traffic, and shows what the canary does.

  python scripts/lab.py <command>

Commands
  status                          what each runtime serves now, and every alarm
  golden                          build the golden image with EC2 Image Builder and wait for it (about 15-25 minutes)
  release <runtime> <good|bad>    runtime: function · containers · servers · beanstalk
  prompt <good|bad>               put prompt v2 behind a 5% split (good), or send out a broken prompt (bad)
  split                           which prompt 1,000 different claims get
  summary                         ask the model for one customer summary
  advise <runtime>                the AI teammate: read the canary's numbers and recommend forward or back
  history                         every deployment, and why each one stopped
  cleanup                         delete what the releases made outside Terraform (images, versions)
"""
import base64, collections, io, json, os, random, subprocess, sys, threading, time, urllib.error, urllib.request, zipfile
from concurrent.futures import ThreadPoolExecutor
import boto3
from botocore.config import Config

HERE = os.path.dirname(os.path.abspath(__file__))
LAB = os.path.dirname(HERE)
TF = os.path.join(LAB, "terraform")
OUT = {k: v["value"] for k, v in json.loads(subprocess.run(["terraform", f"-chdir={TF}", "output", "-json"],
       capture_output=True, text=True, check=True).stdout).items()}
S = boto3.Session(region_name="us-east-1")
CFG = Config(max_pool_connections=30, retries={"max_attempts": 6, "mode": "adaptive"})
lam = S.client("lambda", config=Config(max_pool_connections=30, retries={"max_attempts": 3, "mode": "standard"}))  # adaptive retries would slow the test traffic
ecs, asg, ec2, eb, cw = (S.client(n, config=CFG) for n in ("ecs", "autoscaling", "ec2", "elasticbeanstalk", "cloudwatch"))
cd, ac, ib, s3 = (S.client(n) for n in ("codedeploy", "appconfig", "imagebuilder", "s3"))
FN, NAME = OUT["function_name"], "halcyon-trk203"
VERSIONS = {"good": ("2.0.1", "0"), "bad": ("2.0.0", "1")}
DAMAGE = ["hail", "bumper", "windscreen"]


# ---------------------------------------------------------------- customer traffic
class Traffic:
    """Steady customer requests in the background; counts answers by release and by result."""

    def __init__(self, runtime, per_second=8):
        self.runtime, self.gap, self.stop = runtime, 1 / per_second, False
        self.window, self.total, self.lock = collections.Counter(), collections.Counter(), threading.Lock()
        self.pool = ThreadPoolExecutor(12)
        threading.Thread(target=self.run, daemon=True).start()

    def one(self):
        claim, damage = f"CLM-{random.randint(1000, 999999)}", random.choice(DAMAGE)
        try:
            if self.runtime == "function":
                r = lam.invoke(FunctionName=FN, Qualifier="live", Payload=json.dumps({"claim": claim, "damage": damage}))
                key = (f"v{r['ExecutedVersion']}", "error" if r.get("FunctionError") else "ok")
            else:
                with urllib.request.urlopen(f"{OUT[self.runtime + '_url']}/estimate?claim={claim}&damage={damage}", timeout=8) as r:
                    key = (r.headers.get("X-Release", "?"), "ok")
        except urllib.error.HTTPError as e:
            key = (e.headers.get("X-Release") or "load balancer", "error")
        except Exception as e:
            key = ("no answer", type(e).__name__)
        with self.lock:
            self.window[key] += 1
            self.total[key] += 1

    def run(self):
        while not self.stop:
            self.pool.submit(self.one)
            time.sleep(self.gap)

    def read(self):
        with self.lock:
            w, self.window = self.window, collections.Counter()
        return show(w)


def show(counts):
    by = collections.defaultdict(lambda: [0, 0])
    for (rel, res), n in counts.items():
        by[rel][0 if res == "ok" else 1] += n
    total = sum(counts.values()) or 1
    return " · ".join(f"{rel}: {sum(v)} ({100 * sum(v) // total}%)" + (f" {v[1]} failed" if v[1] else "") for rel, v in sorted(by.items())) or "no requests"


def alarm(name):
    return cw.describe_alarms(AlarmNames=[name])["MetricAlarms"][0]["StateValue"]


def wait_for_ok(name):
    """A release can't start while its own alarm is firing: the service would stop it at once."""
    while alarm(name) != "OK":
        print(f"  waiting for {name} to go back to OK (now {alarm(name)})", flush=True)
        time.sleep(20)


def watch(runtime, alarm_name, state, limit=1800, step=20):
    """Print one line every `step` seconds until state() returns (text, finished)."""
    t0, tr = time.time(), Traffic(runtime)
    last = None
    while time.time() - t0 < limit:
        time.sleep(step)
        text, done = state()
        el = int(time.time() - t0)
        print(f"  {el // 60:02d}:{el % 60:02d}  {tr.read():<58} alarm {alarm(alarm_name) if alarm_name else 'health checks':<14} {text}", flush=True)
        if done:
            last = last or time.time()
            if time.time() - last >= step:  # one more window, to show what customers get afterwards
                break
    tr.stop = True
    time.sleep(1)
    print(f"  whole run: {show(tr.total)}")


# ---------------------------------------------------------------- releases
def rel_function(kind):
    version, brk = VERSIONS[kind]
    wait_for_ok(OUT["alarms"]["function"])
    cur = lam.get_function_configuration(FunctionName=FN)
    env = dict(cur["Environment"]["Variables"], RELEASE=version, BREAK=brk)
    lam.update_function_configuration(FunctionName=FN, Environment={"Variables": env})
    lam.get_waiter("function_updated_v2").wait(FunctionName=FN)
    new = lam.publish_version(FunctionName=FN, Description=f"release {version}")["Version"]
    lam.get_waiter("published_version_active").wait(FunctionName=FN, Qualifier=new)
    old = lam.get_alias(FunctionName=FN, Name="live")["FunctionVersion"]
    spec = {"version": 0.0, "Resources": [{"estimate": {"Type": "AWS::Lambda::Function", "Properties": {
        "Name": FN, "Alias": "live", "CurrentVersion": old, "TargetVersion": new}}}]}
    d = cd.create_deployment(applicationName=f"{NAME}-estimate-fn", deploymentGroupName="live", description=f"release {version}",
                             revision={"revisionType": "AppSpecContent", "appSpecContent": {"content": json.dumps(spec)}})["deploymentId"]
    print(f"function: release {version} is version {new}; live is on version {old}. CodeDeploy {d}, 10% for 3 minutes, then the rest")

    def state():
        i = cd.get_deployment(deploymentId=d)["deploymentInfo"]
        a = lam.get_alias(FunctionName=FN, Name="live")
        w = a.get("RoutingConfig", {}).get("AdditionalVersionWeights", {})
        t = f"CodeDeploy {i['status']}, live = v{a['FunctionVersion']}" + "".join(f" + {int(x * 100)}% v{v}" for v, x in w.items())
        if i.get("errorInformation"):
            t += f" · {i['errorInformation']['code']}"
        if i.get("rollbackInfo", {}).get("rollbackDeploymentId"):
            t += f" · rollback {i['rollbackInfo']['rollbackDeploymentId']}"
        return t, i["status"] in ("Succeeded", "Failed", "Stopped")
    watch("function", OUT["alarms"]["function"], state)


def newest_ecs_deployment():
    ds = ecs.list_service_deployments(cluster=OUT["cluster"], service="estimate")["serviceDeployments"]
    return max(ds, key=lambda d: d["createdAt"])["serviceDeploymentArn"] if ds else None


def rel_containers(kind):
    if kind == "watch":  # pick up a canary that's already running
        return watch_containers(newest_ecs_deployment())
    version, brk = VERSIONS[kind]
    wait_for_ok(OUT["alarms"]["containers"])
    before = newest_ecs_deployment()
    svc = ecs.describe_services(cluster=OUT["cluster"], services=["estimate"])["services"][0]
    td = ecs.describe_task_definition(taskDefinition=svc["taskDefinition"])["taskDefinition"]
    td["containerDefinitions"][0]["environment"] = [{"name": "RELEASE", "value": version}, {"name": "BREAK", "value": brk}]
    keep = ("family", "executionRoleArn", "networkMode", "containerDefinitions", "requiresCompatibilities", "cpu", "memory")
    new = ecs.register_task_definition(**{k: td[k] for k in keep})["taskDefinition"]
    ecs.update_service(cluster=OUT["cluster"], service="estimate", taskDefinition=new["taskDefinitionArn"])
    print(f"containers: release {version} is task definition revision {new['revision']} (was {td['revision']}). ECS canary, 10% for 3 minutes, then the rest")
    while (arn := newest_ecs_deployment()) == before:  # the new deployment takes a few seconds to appear
        time.sleep(3)
    watch_containers(arn)


def watch_containers(arn):
    def state():
        d = ecs.describe_service_deployments(serviceDeploymentArns=[arn])["serviceDeployments"][0]
        t = f"ECS {d['status']}" + (f", stage {d['lifecycleStage']}" if d.get("lifecycleStage") else "")
        if d.get("rollback", {}).get("reason"):
            t += f" · {d['rollback']['reason'][:110]}"
        return t, d["status"] in ("SUCCESSFUL", "STOPPED", "ROLLBACK_SUCCESSFUL", "ROLLBACK_FAILED")
    watch("containers", OUT["alarms"]["containers"], state)


def golden_ami():
    imgs = ec2.describe_images(Owners=["self"], Filters=[{"Name": "tag:Episode", "Values": ["AWS-TRK2.03"]}])["Images"]
    if not imgs:
        raise SystemExit("no golden image yet: run `golden` first")
    return sorted(imgs, key=lambda i: i["CreationDate"])[-1]


def rel_servers(kind):
    version, brk = VERSIONS[kind]
    wait_for_ok(OUT["alarms"]["servers"])
    img, lt = golden_ami(), OUT["launch_template_id"]
    boot = f"#!/bin/bash\nprintf 'RELEASE={version}\\nBREAK={brk}\\nPORT=8000\\n' > /etc/estimate.env\nsystemctl enable --now estimate\n"
    v = ec2.create_launch_template_version(LaunchTemplateId=lt, SourceVersion="1", VersionDescription=f"release {version} on the golden image",
        LaunchTemplateData={"ImageId": img["ImageId"], "UserData": base64.b64encode(boot.encode()).decode()})["LaunchTemplateVersion"]["VersionNumber"]
    rid = asg.start_instance_refresh(AutoScalingGroupName=OUT["asg"], Strategy="Rolling",
        DesiredConfiguration={"LaunchTemplate": {"LaunchTemplateId": lt, "Version": str(v)}},
        Preferences={"MinHealthyPercentage": 100, "MaxHealthyPercentage": 125, "InstanceWarmup": 45, "CheckpointPercentages": [25, 100],
                     "CheckpointDelay": 180, "AutoRollback": True, "SkipMatching": False,
                     "AlarmSpecification": {"Alarms": [OUT["alarms"]["servers"]]}})["InstanceRefreshId"]
    print(f"servers: release {version} is launch template version {v}, image {img['Name']}. Instance refresh {rid[:8]}, one server (25%), wait 3 minutes, then the rest")

    def state():
        r = asg.describe_instance_refreshes(AutoScalingGroupName=OUT["asg"], InstanceRefreshIds=[rid])["InstanceRefreshes"][0]
        t = f"refresh {r['Status']} {r.get('PercentageComplete', 0)}%"
        if r.get("RollbackDetails"):
            t += f" · {r['RollbackDetails'].get('RollbackReason', '')[:120]}"
        elif r.get("StatusReason") and "checkpoint" in r["StatusReason"].lower():
            t += " · waiting at the checkpoint"
        return t, r["Status"] in ("Successful", "Failed", "Cancelled", "RollbackSuccessful", "RollbackFailed")
    watch("servers", OUT["alarms"]["servers"], state, limit=2400, step=30)


def rel_beanstalk(kind):
    version, brk = VERSIONS[kind]
    buf = io.BytesIO()
    with zipfile.ZipFile(buf, "w", zipfile.ZIP_DEFLATED) as z:
        z.write(os.path.join(LAB, "app", "estimate.py"), "estimate.py")
        z.writestr("Procfile", "web: python estimate.py\n")
        z.writestr("release.json", json.dumps({"release": version, "break": int(brk)}))
    s3.put_object(Bucket=OUT["bundles_bucket"], Key=f"estimate-{version}.zip", Body=buf.getvalue())
    app, env = f"{NAME}-estimate", f"{NAME}-production"
    try:
        eb.create_application_version(ApplicationName=app, VersionLabel=version, SourceBundle={"S3Bucket": OUT["bundles_bucket"], "S3Key": f"estimate-{version}.zip"})
    except eb.exceptions.ClientError as e:
        if "already exists" not in str(e):
            raise
    from datetime import datetime, timezone
    began = datetime.now(timezone.utc)
    eb.update_environment(ApplicationName=app, EnvironmentName=env, VersionLabel=version)
    print(f"beanstalk: application version {version}. Traffic splitting, 10% to new servers for 5 minutes, then the rest")
    seen = set()

    def state():
        e = eb.describe_environments(EnvironmentNames=[env], IncludeDeleted=False)["Environments"][0]
        ev = [x for x in eb.describe_events(EnvironmentName=env, StartTime=began, MaxRecords=50)["Events"] if (x["EventDate"], x["Message"]) not in seen]
        for x in reversed(ev):
            seen.add((x["EventDate"], x["Message"]))
            print(f"         event {x['Severity']:<5} {x['Message'][:175]}")
        return f"environment {e['Status']}, health {e.get('HealthStatus', e['Health'])}, version {e['VersionLabel']}", e["Status"] == "Ready" and len(seen) > 1
    watch("beanstalk", None, state, limit=2400, step=30)


# ---------------------------------------------------------------- AppConfig
def flag(kind):
    v1 = {"prompt": "Write one plain sentence telling the customer that claim {claim} has a repair estimate of {amount} US dollars.", "prompt_version": "v1", "model": "amazon.nova-micro-v1:0"}
    v2 = {"prompt": "You are a claims assistant. In two short, friendly sentences, tell the customer that claim {claim} has a repair estimate of {amount} US dollars and that an adjuster will confirm it.", "prompt_version": "v2", "model": "amazon.nova-lite-v1:0"}
    if kind == "bad":  # the placeholders got lost in an edit
        v2 = dict(v2, prompt="You are a claims assistant. Tell the customer about their estimate.", prompt_version="v3")
    pct = 5 if kind == "good" else 50
    attr = {k: {"constraints": {"type": "string", "required": True}} for k in v1}
    return pct, {"version": "1", "flags": {"summary_prompt": {"name": "summary_prompt", "attributes": attr}}, "values": {"summary_prompt": {"_variants": [
        {"name": "canary", "enabled": True, "rule": f"(split pct::{pct} by::$claimId)", "attributeValues": v2},
        {"name": "current", "enabled": True, "attributeValues": v1}]}}}


def cmd_prompt(kind):
    a = OUT["appconfig"]
    pct, body = flag(kind)
    n = ac.create_hosted_configuration_version(ApplicationId=a["app"], ConfigurationProfileId=a["profile"], ContentType="application/json",
        Description=f"{kind}: new prompt for {pct}% of claims", Content=json.dumps(body).encode())["VersionNumber"]
    d = ac.start_deployment(ApplicationId=a["app"], EnvironmentId=a["env"], ConfigurationProfileId=a["profile"], ConfigurationVersion=str(n),
        DeploymentStrategyId=a["strategy"])["DeploymentNumber"]
    print(f"prompt: configuration version {n}, new prompt for {pct}% of claims. AppConfig deployment {d}: 2 minutes to reach every caller, then a 4-minute watch")

    def state():
        x = ac.get_deployment(ApplicationId=a["app"], EnvironmentId=a["env"], DeploymentNumber=d)
        ev = x["EventLog"][0]["Description"] if x.get("EventLog") else ""
        return f"AppConfig {x['State']} {x['PercentageComplete']:.0f}% · {ev[:100]}", x["State"] in ("COMPLETE", "ROLLED_BACK", "REVERTED")
    watch("function", OUT["alarms"]["function"], state)


def cmd_split(n=1000):
    def one(i):
        r = json.loads(lam.invoke(FunctionName=FN, Qualifier="live", Payload=json.dumps({"claim": f"CLM-{100000 + i}", "damage": "bumper"}))["Payload"].read())
        return r.get("prompt_version", "error"), r.get("model", "")
    with ThreadPoolExecutor(20) as p:
        c = collections.Counter(p.map(one, range(int(n))))
    for (v, m), k in sorted(c.items()):
        print(f"  prompt {v} on {m}: {k} of {n} claims ({100 * k / int(n):.1f}%)")
    again = {one(i) for i in [7] * 20}
    print(f"  the same claim asked 20 times got: {', '.join(sorted(v for v, _ in again))}")


def cmd_summary():
    print(json.dumps(json.loads(lam.invoke(FunctionName=FN, Qualifier="live", Payload=json.dumps(
        {"claim": "CLM-1234", "damage": "hail", "write_summary": True}))["Payload"].read()), indent=1))


# ---------------------------------------------------------------- the AI teammate
def cmd_advise(runtime):
    """Code reads the numbers. The model may only comment on them. The alarm, not either of these, decides."""
    name = OUT["alarms"][runtime]
    hist = cw.describe_alarm_history(AlarmName=name, HistoryItemType="StateUpdate", MaxRecords=6)["AlarmHistoryItems"]
    facts = {"runtime": runtime, "alarm": name, "state_now": alarm(name), "recent": [f"{h['Timestamp']:%H:%M:%S} {h['HistorySummary']}" for h in hist]}
    facts["code_verdict"] = "roll back: the alarm fired during the release" if any("to ALARM" in h for h in facts["recent"]) else "no reason to stop: the alarm hasn't fired"
    print(json.dumps(facts, indent=1))
    try:
        r = S.client("bedrock-runtime").converse(modelId="amazon.nova-micro-v1:0", inferenceConfig={"maxTokens": 150}, messages=[{"role": "user", "content": [{
            "text": "You watch canary releases. In two sentences, recommend roll forward or roll back, using only these facts: " + json.dumps(facts)}]}])
        print("model:", r["output"]["message"]["content"][0]["text"])
    except Exception as e:
        print("model: not available,", f"{type(e).__name__}: {str(e)[:170]}")


# ---------------------------------------------------------------- the rest
def cmd_golden():
    going = [i["arn"] for i in ib.list_image_pipeline_images(imagePipelineArn=OUT["image_pipeline_arn"])["imageSummaryList"]
             if i["state"]["status"] not in ("AVAILABLE", "FAILED", "CANCELLED", "DELETED")]
    arn = going[0] if going else ib.start_image_pipeline_execution(imagePipelineArn=OUT["image_pipeline_arn"])["imageBuildVersionArn"]
    t0, last = time.time(), None
    while True:
        im = ib.get_image(imageBuildVersionArn=arn)["image"]
        st = im["state"]["status"]
        if st != last:
            print(f"  {int(time.time() - t0) // 60:02d}:{int(time.time() - t0) % 60:02d}  {st}", flush=True)
            last = st
        if st in ("AVAILABLE", "FAILED", "CANCELLED"):
            break
        time.sleep(20)
    if st != "AVAILABLE":
        raise SystemExit(im["state"].get("reason"))
    for w in ib.list_workflow_executions(imageBuildVersionArn=arn)["workflowExecutions"]:
        print(f"  workflow {w['type']:<13} {w['status']:<10} steps {w.get('totalStepsSucceeded')}/{w.get('totalStepCount')}")
    a = golden_ami()
    print(f"  golden image: {a['Name']} ({a['ImageId']}), parent Amazon Linux 2023, updated and tested")


def cmd_status():
    a = lam.get_alias(FunctionName=FN, Name="live")["FunctionVersion"]
    v = lam.get_function_configuration(FunctionName=FN, Qualifier=a)["Environment"]["Variables"]["RELEASE"]
    print(f"  function    live = version {a}, release {v}")
    for r in ("containers", "servers", "beanstalk"):
        try:
            got = collections.Counter(json.loads(urllib.request.urlopen(OUT[r + "_url"] + "/health", timeout=8).read())["release"] for _ in range(20))
            print(f"  {r:<11} release {', '.join(f'{k} ({n} of 20 answers)' for k, n in got.items())}")
        except Exception as e:
            print(f"  {r:<11} {type(e).__name__}: {e}")
    for k, n in OUT["alarms"].items():
        print(f"  alarm {n}: {alarm(n)}")


def cmd_history():
    ids = cd.list_deployments(applicationName=f"{NAME}-estimate-fn", deploymentGroupName="live")["deployments"]
    print("function (CodeDeploy)")
    for i in sorted((cd.get_deployment(deploymentId=x)["deploymentInfo"] for x in ids), key=lambda i: i["createTime"]):
        print(f"  {i['createTime']:%H:%M:%S} {i['deploymentId']} {i['status']:<10} by {i.get('creator')} · {i.get('description', '')[:60]} {i.get('errorInformation', {}).get('message', '')[:120]}")
    print("containers (ECS)")
    ds = [x["serviceDeploymentArn"] for x in ecs.list_service_deployments(cluster=OUT["cluster"], service="estimate")["serviceDeployments"]]
    for d in sorted(ecs.describe_service_deployments(serviceDeploymentArns=ds)["serviceDeployments"], key=lambda d: d["createdAt"]):
        print(f"  {d['createdAt']:%H:%M:%S} {d['status']} {d.get('rollback', {}).get('reason', '')[:150]}")
    print("servers (instance refresh)")
    for r in sorted(asg.describe_instance_refreshes(AutoScalingGroupName=OUT["asg"])["InstanceRefreshes"], key=lambda r: r["StartTime"]):
        print(f"  {r['StartTime']:%H:%M:%S} {r['Status']} {r.get('RollbackDetails', {}).get('RollbackReason', '')[:150]}")
    print("prompt (AppConfig)")
    a = OUT["appconfig"]
    for d in reversed(ac.list_deployments(ApplicationId=a["app"], EnvironmentId=a["env"])["Items"]):
        print(f"  {d['StartedAt']:%H:%M:%S} version {d['ConfigurationVersion']} {d['State']}")


def cmd_cleanup():
    for i in ec2.describe_images(Owners=["self"], Filters=[{"Name": "name", "Values": [f"{NAME}-golden-*"]}])["Images"]:  # by name: a cancelled build has no tags
        ec2.deregister_image(ImageId=i["ImageId"])
        for b in i["BlockDeviceMappings"]:
            if b.get("Ebs", {}).get("SnapshotId"):
                ec2.delete_snapshot(SnapshotId=b["Ebs"]["SnapshotId"])
        print("deleted image and snapshot:", i["Name"])
    for v in ib.list_images(owner="Self")["imageVersionList"]:
        if v["name"].startswith(NAME):
            for b in ib.list_image_build_versions(imageVersionArn=v["arn"])["imageSummaryList"]:
                ib.delete_image(imageBuildVersionArn=b["arn"])
                print("deleted Image Builder record:", b["arn"].split("/", 1)[1])
    a = OUT["appconfig"]
    for v in ac.list_hosted_configuration_versions(ApplicationId=a["app"], ConfigurationProfileId=a["profile"])["Items"]:
        if v["VersionNumber"] > 1:
            ac.delete_hosted_configuration_version(ApplicationId=a["app"], ConfigurationProfileId=a["profile"], VersionNumber=v["VersionNumber"])
            print("deleted prompt configuration version", v["VersionNumber"])
    # AppConfig refuses to delete a configuration that something read in the last hour. This is the lab's own, so say so.
    for what, f, key in (("environment", ac.delete_environment, {"EnvironmentId": a["env"]}), ("profile", ac.delete_configuration_profile, {"ConfigurationProfileId": a["profile"]})):
        f(ApplicationId=a["app"], DeletionProtectionCheck="BYPASS", **key)
        print("deleted AppConfig", what)
    for td in ecs.list_task_definitions(familyPrefix=f"{NAME}-estimate", status="ACTIVE")["taskDefinitionArns"]:
        if not td.endswith(":1"):
            ecs.deregister_task_definition(taskDefinition=td)
            print("deregistered task definition", td.rsplit("/", 1)[1])
    try:
        S.client("logs").delete_log_group(logGroupName=f"/aws/imagebuilder/{NAME}-golden")
    except Exception:
        pass


def main():
    if len(sys.argv) < 2:
        return print(__doc__)
    cmd, args = sys.argv[1], sys.argv[2:]
    if cmd == "release":
        return globals()["rel_" + args[0]](args[1])
    globals()["cmd_" + cmd](*args)


if __name__ == "__main__":
    main()
