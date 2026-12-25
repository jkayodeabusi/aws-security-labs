"""Runs the TRK2.08 lab from your computer.
  door [22] [--config]      open a port to the whole internet, then time how long it stays open
  who                       what the runbook wrote down about the last closed door
  storm [300]               a night of alerts: send them, then count what a person gets to see
  break | restore           put the wrong address in the setting | ask for the approval to put it back
  approve                   answer the approval as the person on call
  agent                     let AWS Ops Agent investigate the broken lookup, and print what it found
  patch scan|install        run the patch baseline and read the result
  servers                   the fleet: agent status, inventory, patch state, and that nothing can come in
  third                     start a third database server: the contract covers two
  health                    test the AWS Health rule with a sample event
  status                    everything open right now
  cleanup                   remove what the runs created. Then: terraform -chdir=terraform destroy"""
import json, random, re, subprocess, sys, time
from datetime import datetime, timedelta, timezone
from pathlib import Path
import boto3
from botocore.exceptions import ClientError

ROOT = Path(__file__).resolve().parents[1]
OUT = {k: v["value"] for k, v in json.loads(subprocess.check_output(["terraform", f"-chdir={ROOT / 'terraform'}", "output", "-json"])).items()}
NAME, REGION, S = OUT["name"], "us-east-1", boto3.Session(region_name="us-east-1")
ec2, ssm, lam, cw, ops = (S.client(x) for x in ("ec2", "ssm", "lambda", "cloudwatch", "devops-agent"))
now = lambda: datetime.now(timezone.utc)


def say(*a):
    print(" ", *a, flush=True)


def clock(t):
    return t.astimezone().strftime("%H:%M:%S")


def is_open(port):
    r = ec2.describe_security_group_rules(Filters=[{"Name": "group-id", "Values": [OUT["group"]]}])["SecurityGroupRules"]
    return any(not x["IsEgress"] and x["FromPort"] == port and x.get("CidrIpv4") == "0.0.0.0/0" for x in r)


def door(port="22", way=""):
    port, ev = int(port), S.client("events")
    rule = {"GroupId": OUT["group"], "IpPermissions": [{"IpProtocol": "tcp", "FromPort": port, "ToPort": port, "IpRanges": [{"CidrIp": "0.0.0.0/0"}]}]}
    if is_open(port):
        ec2.revoke_security_group_ingress(**rule); say(f"port {port} was still open from an earlier run: closed it first")
    if way == "--config":
        ev.disable_rule(Name=OUT["rule"]); say("the fast way is switched off: only AWS Config is watching")
    try:
        t0 = time.time()
        ec2.authorize_security_group_ingress(GroupId=OUT["group"], IpPermissions=[{"IpProtocol": "tcp", "FromPort": port, "ToPort": port, "IpRanges": [{"CidrIp": "0.0.0.0/0", "Description": "just for tonight"}]}])
        say(f"{clock(now())}  port {port} is open to the whole internet")
        while is_open(port) and time.time() - t0 < 1500:
            time.sleep(1)
        took = time.time() - t0
        say(f"{clock(now())}  port {port} is " + ("STILL OPEN" if is_open(port) else f"closed again. It was open for {int(took // 60)} min {int(took % 60)} s"))
        say("port 443, the allowed one, is", "still open" if is_open(443) else "CLOSED (wrong)")
    finally:
        if is_open(port):
            ec2.revoke_security_group_ingress(**rule); say(f"stopped early, so this script closed port {port} itself")
        if way == "--config":
            ev.enable_rule(Name=OUT["rule"]); say("the fast way is on again")


def items(source=None, status="Open", hours=6):
    f = [{"Key": "Status", "Values": [status], "Operator": "Equal"}, {"Key": "CreatedTime", "Values": [(now() - timedelta(hours=hours)).strftime("%Y-%m-%dT%H:%M:%SZ")], "Operator": "GreaterThan"}]
    if source:
        f.append({"Key": "Source", "Values": [source], "Operator": "Equal"})
    return [i for p in ssm.get_paginator("describe_ops_items").paginate(OpsItemFilters=f) for i in p["OpsItemSummaries"]]


def who():
    for i in items("self-healing"):
        say(i["Title"])
        for part in ssm.get_ops_item(OpsItemId=i["OpsItemId"])["OpsItem"]["Description"].split(". "):
            say("   ", part.replace(OUT["caller"].split(":")[4], "<account>"))


CAUSES = [("claims-db", "critical", "connection refused", 90), ("payment-partner", "high", "timeout after 30 s", 60)]
NOISE = [("cpu", "low", "CPU above 60%"), ("disk", "info", "log rotated"), ("cert", "low", "certificate expires in 80 days"), ("deploy", "info", "deployment finished")]


def storm(n="300"):
    n, sqs = int(n), S.client("sqs")
    a = [{"cause": c, "severity": s, "text": t} for c, s, t, k in CAUSES for _ in range(k * n // 300)]
    a += [dict(zip(("cause", "severity", "text"), random.choice(NOISE))) for _ in range(n - len(a))]
    random.shuffle(a)
    t0 = time.time()
    for i in range(0, n, 10):
        r = sqs.send_message_batch(QueueUrl=OUT["queue"], Entries=[{"Id": str(j), "MessageBody": json.dumps(x)} for j, x in enumerate(a[i:i + 10])])
        assert not r.get("Failed"), r
    loud = sum(x["severity"] in ("high", "critical") for x in a)
    say(f"{n} alerts sent in {time.time() - t0:.0f} s: {loud} serious, {n - loud} noise")
    while time.time() - t0 < 180:
        q = sqs.get_queue_attributes(QueueUrl=OUT["queue"], AttributeNames=["ApproximateNumberOfMessages", "ApproximateNumberOfMessagesNotVisible"])["Attributes"]
        if not any(int(v) for v in q.values()):
            break
        time.sleep(5)
    time.sleep(5)
    seen = items("alerts")
    say(f"what the person on call sees: {len(seen)} OpsItems")
    for i in seen:
        say(f"  severity {i['Severity']}  {i['Title']}")


def invoke():
    r = lam.invoke(FunctionName=OUT["function"], Payload=json.dumps({"claim": "H-1001"}))
    return not r.get("FunctionError"), r["Payload"].read().decode()


def alarm():
    return cw.describe_alarms(AlarmNames=[OUT["alarm"]])["MetricAlarms"][0]


def break_():
    v = ssm.put_parameter(Name=OUT["setting"], Value="claims-db.halcyon.internl", Overwrite=True)["Version"]
    say(f"{clock(now())}  someone saved a new address (version {v}) with one letter missing")
    t0 = time.time(); time.sleep(12)
    ok, text = invoke()
    say("the lookup answers" if ok else f"the lookup fails: {json.loads(text)['errorMessage']}")
    while alarm()["StateValue"] != "ALARM" and time.time() - t0 < 300:
        time.sleep(5)
    say(f"alarm: {alarm()['StateValue']} after {int(time.time() - t0)} s")


def last_run(doc):
    return ssm.describe_automation_executions(Filters=[{"Key": "DocumentNamePrefix", "Values": [f"{NAME}-{doc}"]}], MaxResults=1)["AutomationExecutionMetadataList"][0]["AutomationExecutionId"]


def restore():
    h = ssm.get_parameter_history(Name=OUT["setting"])["Parameters"]
    good, bad = h[-2], h[-1]
    r = ssm.start_automation_execution(DocumentName=f"{NAME}-restore-setting", Parameters={k: [v] for k, v in {
        "AutomationAssumeRole": OUT["runbook_role"], "Approver": OUT["caller"], "Topic": OUT["topic"], "Parameter": OUT["setting"], "Version": str(good["Version"]), "Function": OUT["function"],
        "Reason": f"The claims lookup fails since version {bad['Version']} ({bad['Value']}). Put back version {good['Version']} ({good['Value']})?"}.items()})
    time.sleep(8)
    e = ssm.get_automation_execution(AutomationExecutionId=r["AutomationExecutionId"])["AutomationExecution"]
    say(f"runbook {r['AutomationExecutionId'][:8]}: {e['AutomationExecutionStatus']}. The question: {bad['Value']}  back to  {good['Value']}")
    say("nothing has changed yet:", ssm.get_parameter(Name=OUT["setting"])["Parameter"]["Value"])


def approve():
    run = last_run("restore-setting")
    t0 = time.time()
    ssm.send_automation_signal(AutomationExecutionId=run, SignalType="Approve", Payload={"Comment": ["I compared both values"]})
    while (e := ssm.get_automation_execution(AutomationExecutionId=run)["AutomationExecution"])["AutomationExecutionStatus"] in ("InProgress", "Waiting", "Pending") and time.time() - t0 < 180:
        time.sleep(3)
    say(f"approved. Runbook: {e['AutomationExecutionStatus']} {int(time.time() - t0)} s later")
    for s in e["StepExecutions"]:
        say(f"  {s['StepName']:14} {s['StepStatus']}")
    say("the setting is", ssm.get_parameter(Name=OUT["setting"])["Parameter"]["Value"], "and the lookup", "answers" if invoke()[0] else "STILL FAILS")


def mask(text):
    """Account numbers and internet addresses don't belong on a screen."""
    return re.sub(r"\b(?!10\.|0\.)\d{1,3}(\.\d{1,3}){3}\b", "<ip>", re.sub(r"\b\d{12}\b", "<account>", text))


def web_app(ops, space):
    if ops.get_agent_space(agentSpaceId=space) and OUT.get("agent_web_role"):
        try:
            ops.enable_operator_app(agentSpaceId=space, authFlow="iam", operatorAppRoleArn=OUT["agent_web_role"]); say("the agent's web app is on")
        except ClientError as e:
            if e.response["Error"]["Code"] != "ConflictException":
                raise


def agent():
    sp = OUT["agent_space"]
    if not sp:
        sys.exit("  switch it on first: enable_ops_agent = true, then apply")
    if not ops.list_associations(agentSpaceId=sp)["associations"]:
        ops.associate_service(agentSpaceId=sp, serviceId="aws", configuration={"aws": {"assumableRoleArn": OUT["agent_role"], "accountId": OUT["caller"].split(":")[4], "accountType": "monitor"}})
        say("the agent may read this account, through a role that can't change anything")
    web_app(ops, sp)
    a, t0 = alarm(), time.time()
    t = ops.create_backlog_task(agentSpaceId=sp, taskType="INVESTIGATION", priority="HIGH", title="The claims lookup fails",
        description=f"CloudWatch alarm {a['AlarmName']} in {REGION} went to {a['StateValue']} at {a['StateUpdatedTimestamp'].isoformat()}. The Lambda function {OUT['function']} returns errors. Find the root cause and who or what changed.")["task"]
    say(f"{clock(now())}  investigation started")
    while t["status"] not in ("COMPLETED", "FAILED", "TIMED_OUT", "CANCELED") and time.time() - t0 < 1500:
        time.sleep(10); t = ops.get_backlog_task(agentSpaceId=sp, taskId=t["taskId"])["task"]
    say(f"{clock(now())}  {t['status']} after {int(time.time() - t0)} s", t.get("statusReason", ""))
    for x in ops.list_executions(agentSpaceId=sp, taskId=t["taskId"]).get("executions", []):
        for p in range(50):
            r = ops.list_journal_records(agentSpaceId=sp, executionId=x["executionId"], order="ASC", limit=100, **({"nextToken": tok} if p else {}))
            for rec in r["records"]:
                text = rec["content"] if isinstance(rec["content"], str) else json.dumps(rec["content"])
                say(f"[{rec['recordType']}] {mask(text)[:1500]}")
            tok = r.get("nextToken")
            if not tok:
                break


def patch(op="scan"):
    t0 = time.time()
    c = ssm.send_command(DocumentName="AWS-RunPatchBaseline", Targets=[{"Key": "tag:PatchGroup", "Values": [NAME]}], MaxConcurrency="1", MaxErrors="0",
                         Parameters={"Operation": [op.capitalize()], "RebootOption": ["RebootIfNeeded"]})["Command"]["CommandId"]
    time.sleep(5)
    while ssm.list_commands(CommandId=c)["Commands"][0]["Status"] in ("Pending", "InProgress"):
        time.sleep(5)
    say(f"{op}: {ssm.list_commands(CommandId=c)['Commands'][0]['Status']} on one server at a time, {int(time.time() - t0)} s")
    patches()


def patches():
    for s in ssm.describe_instance_patch_states(InstanceIds=OUT["servers"])["InstancePatchStates"]:
        say(f"{s['InstanceId'][:6]}…{s['InstanceId'][-4:]}  security fixes missing {s['MissingCount']:3}  installed {s['InstalledCount']:3}  waiting for a restart {s.get('InstalledPendingRebootCount', 0)}  failed {s['FailedCount']}")


def servers():
    for i in ssm.describe_instance_information(Filters=[{"Key": "tag:PatchGroup", "Values": [NAME]}])["InstanceInformationList"]:
        n = ssm.list_inventory_entries(InstanceId=i["InstanceId"], TypeName="AWS:InstanceInformation").get("Entries")
        say(f"{i['InstanceId'][:6]}…{i['InstanceId'][-4:]}  {i['PingStatus']}  {i['PlatformName']} {i['PlatformVersion']}  agent {i['AgentVersion']}  inventory {'yes' if n else 'not yet'}")
    groups = {g["GroupId"] for r in ec2.describe_instances(InstanceIds=OUT["servers"])["Reservations"] for x in r["Instances"] for g in x["SecurityGroups"]}
    rules = [r for r in ec2.describe_security_group_rules(Filters=[{"Name": "group-id", "Values": list(groups)}])["SecurityGroupRules"] if not r["IsEgress"]]
    keys = [x.get("KeyName") for r in ec2.describe_instances(InstanceIds=OUT["servers"])["Reservations"] for x in r["Instances"] if x.get("KeyName")]
    say(f"rules that let anything in: {len(rules)}. SSH keys: {len(keys)}. Session Manager is the only way to a prompt")
    patches()


def third():
    u = S.client("license-manager").get_license_configuration(LicenseConfigurationArn=OUT["license"])
    say(f"contract: {u['LicenseCount']} servers, in use {u['ConsumedLicenses']}")
    try:
        r = ec2.run_instances(MinCount=1, MaxCount=1, SubnetId=OUT["subnet"], LaunchTemplate={"LaunchTemplateId": OUT["launch_template"]})
        i = r["Instances"][0]["InstanceId"]
        ec2.terminate_instances(InstanceIds=[i]); say("NOT refused: a third server started. Terminated it")
    except ClientError as e:
        say(f"third server REFUSED: {e.response['Error']['Code']}")
        say("  " + e.response["Error"]["Message"].split("Encoded")[0].replace(OUT["caller"].split(":")[4], "<account>")[:200])


def health():
    ev = lambda service, cat: json.dumps({"id": "1", "account": "123456789012", "source": "aws.health", "time": now().strftime("%Y-%m-%dT%H:%M:%SZ"), "region": REGION, "resources": [], "detail-type": "AWS Health Event",
                                          "detail": {"service": service, "eventTypeCategory": cat, "eventTypeCode": f"AWS_{service}_OPERATIONAL_ISSUE"}})
    for s, c in (("EC2", "issue"), ("EC2", "scheduledChange"), ("SAGEMAKER", "issue")):
        hit = S.client("events").test_event_pattern(EventPattern=OUT["health_pattern"], Event=ev(s, c))["Result"]
        say(f"{s:10} {c:16} {'tells us' if hit else 'ignored: we run nothing there'}")


def status():
    say(f"alarm {alarm()['StateValue']}; port 22 {'OPEN' if is_open(22) else 'closed'}; setting {ssm.get_parameter(Name=OUT['setting'])['Parameter']['Value']}")
    for i in items():
        say(f"  OpsItem  severity {i.get('Severity', '-')}  {i['Source']:13} {i['Title'][:90]}")


def cleanup():
    n = 0
    for i in items(hours=72):
        if i["Source"] in ("alerts", "self-healing"):
            ssm.update_ops_item(OpsItemId=i["OpsItemId"], Status="Resolved")
            ssm.delete_ops_item(OpsItemId=i["OpsItemId"]); n += 1
    say(f"{n} OpsItems deleted")
    if OUT["agent_space"]:
        for a in ops.list_associations(agentSpaceId=OUT["agent_space"])["associations"]:
            ops.disassociate_service(agentSpaceId=OUT["agent_space"], associationId=a["associationId"]); say("agent disconnected")
    print("  now run: terraform -chdir=terraform destroy")


if __name__ == "__main__":
    fns = {f.__name__.strip("_"): f for f in (door, who, storm, break_, restore, approve, agent, patch, servers, third, health, status, cleanup)}
    if len(sys.argv) < 2 or sys.argv[1] not in fns:
        sys.exit(__doc__)
    fns[sys.argv[1]](*sys.argv[2:])
