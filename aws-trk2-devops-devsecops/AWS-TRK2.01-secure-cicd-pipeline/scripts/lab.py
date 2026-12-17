"""TRK2.01 lab checks. Reads terraform outputs, assumes the admin role into each
account, and writes evidence files to ../evidence.

  python scripts/lab.py status            pipeline stages of the latest run
  python scripts/lab.py approve "summary" approve the waiting release (prints who approved)
  python scripts/lab.py version           what staging and production serve (via SSM)
  python scripts/lab.py evidence NAME     same as the command, saved to evidence/NAME.txt
  python scripts/lab.py <check>           connection | packages | tests | prodtrail | simulate | intruder | explainer
"""
import json
import subprocess
import sys
import time
from datetime import datetime, timezone
from pathlib import Path

import boto3

HERE = Path(__file__).resolve().parents[1]
TF = HERE / "terraform"
EVID = HERE / "evidence"
OUT = json.loads(subprocess.run(["terraform", f"-chdir={TF}", "output", "-json"], capture_output=True, text=True,
                                check=True).stdout)
o = {k: v["value"] for k, v in OUT.items()}
VARS = dict(map(str.strip, l.split("=", 1)) for l in (TF / "terraform.tfvars").read_text().splitlines() if "=" in l and not l.startswith("#"))
ACCT = {k: VARS[k].strip().strip('"') for k in ("tooling_account_id", "prod_account_id")}
REGION = "us-east-1"
_s = {}


ME = boto3.client("sts").get_caller_identity()["Account"]


def sess(which):
    if which not in _s and ACCT.get(which + "_account_id") == ME:
        _s[which] = boto3.Session(region_name=REGION)  # credentials already in this account
    if which not in _s:
        c = boto3.client("sts").assume_role(RoleArn=f"arn:aws:iam::{ACCT[which + '_account_id']}:role/OrganizationAccountAccessRole",
                                            RoleSessionName=f"trk201-lab-{which}")["Credentials"]
        _s[which] = boto3.Session(c["AccessKeyId"], c["SecretAccessKey"], c["SessionToken"], region_name=REGION)
    return _s[which]


def T(which, svc):
    return sess(which).client(svc)


def ts(d):
    return d.astimezone(timezone.utc).strftime("%H:%M:%S") if d else "-"


def status():
    cp = T("tooling", "codepipeline")
    ex = cp.list_pipeline_executions(pipelineName=o["pipeline_name"], maxResults=5)["pipelineExecutionSummaries"]
    for e in ex[:3]:
        src = (e.get("sourceRevisions") or [{}])[0]
        print(f"execution {e['pipelineExecutionId'][:8]} {e['status']:<11} started {ts(e['startTime'])} "
              f"trigger={e.get('trigger', {}).get('triggerType')} commit={src.get('revisionId', '')[:7]} "
              f"'{(src.get('revisionSummary') or '')[:60]}'")
    st = cp.get_pipeline_state(name=o["pipeline_name"])
    for s in st["stageStates"]:
        for a in s.get("actionStates", []):
            l = a.get("latestExecution", {})
            print(f"  {s['stageName']:<10} {a['actionName']:<24} {l.get('status', '-'):<11} {ts(l.get('lastStatusChange'))} {l.get('summary', '')[:70]}")
    return st


def approve(summary):
    cp = T("tooling", "codepipeline")
    st = cp.get_pipeline_state(name=o["pipeline_name"])
    stage = next(s for s in st["stageStates"] if s["stageName"] == "Approve")
    tok = stage["actionStates"][0]["latestExecution"]["token"]
    cp.put_approval_result(pipelineName=o["pipeline_name"], stageName="Approve", actionName="ReleaseManagerApproval",
                           result={"summary": summary, "status": "Approved"}, token=tok)
    time.sleep(3)
    l = cp.get_pipeline_state(name=o["pipeline_name"])
    a = next(s for s in l["stageStates"] if s["stageName"] == "Approve")["actionStates"][0]["latestExecution"]
    print(f"Approval: {a.get('status')} at {ts(a.get('lastStatusChange'))} by {a.get('lastUpdatedBy', '').split(':')[-1]}")
    print(f"Summary: {a.get('summary')}")


def run_on(which, iid, cmd):
    ssm = T(which, "ssm")
    cid = ssm.send_command(InstanceIds=[iid], DocumentName="AWS-RunShellScript", Parameters={"commands": [cmd]})["Command"]["CommandId"]
    for _ in range(30):
        time.sleep(2)
        try:
            r = ssm.get_command_invocation(CommandId=cid, InstanceId=iid)
        except ssm.exceptions.InvocationDoesNotExist:
            continue
        if r["Status"] not in ("Pending", "InProgress", "Delayed"):
            return r["StandardOutputContent"].strip() or r["StandardErrorContent"].strip()
    return "timeout"


def version():
    for which, iid, name in (("tooling", o["staging_instance_id"], "staging"), ("prod", o["prod_instance_id"], "production")):
        out = run_on(which, iid, "curl -s -m 3 localhost:8080/version; echo; curl -s -m 3 localhost:8080/claims/CLM-1001/status; echo; curl -s -m 3 localhost:8080/claims/PRT-200417/status; echo; curl -s -m 3 'localhost:8080/claims/..%2Fetc%2Fpasswd/status'")
        print(f"{name:<11} {' | '.join(out.splitlines())}")


def connection():
    c = T("tooling", "codeconnections")
    for x in c.list_connections()["Connections"]:
        print(f"{x['ConnectionName']}: {x['ConnectionStatus']} (provider {x['ProviderType']})")


def packages():
    ca = T("tooling", "codeartifact")
    dom = o["codeartifact_domain"]
    for repo in ("claims", "pypi-store"):
        pk = ca.list_packages(domain=dom, repository=repo, format="pypi")["packages"]
        print(f"{repo}: {len(pk)} packages")
        for p in sorted(pk, key=lambda p: p["package"])[:12]:
            v = ca.list_package_versions(domain=dom, repository=repo, format="pypi", package=p["package"])["versions"]
            print(f"   {p['package']:<20} {', '.join(x['version'] for x in v)}  origin={p.get('originConfiguration', {}).get('restrictions', {}).get('upstream', '')}")


def tests():
    cb = T("tooling", "codebuild")
    arn = cb.list_reports_for_report_group(reportGroupArn=f"arn:aws:codebuild:{REGION}:{ACCT['tooling_account_id']}:report-group/{o['build_project']}-claims-tests", sortOrder="DESCENDING")["reports"][:3]
    for r in cb.batch_get_reports(reportArns=arn)["reports"]:
        s = r.get("testSummary", {})
        print(f"report {ts(r['created'])} {r['status']}: total {s.get('total')}, {s.get('statusCounts')}")
        for t in cb.describe_test_cases(reportArn=r["arn"])["testCases"]:
            print(f"   {t['status']:<9} {t['name']}")


def prodtrail():
    ct = T("prod", "cloudtrail")
    ev = ct.lookup_events(LookupAttributes=[{"AttributeKey": "EventName", "AttributeValue": "CreateDeployment"}], MaxResults=5)["Events"]
    for e in ev:
        d = json.loads(e["CloudTrailEvent"])
        who = d["userIdentity"].get("arn", "")
        print(f"{ts(e['EventTime'])} CreateDeployment in production by {who.split(':')[-1]} (invoked by {d.get('userIdentity', {}).get('invokedBy', d.get('sourceIPAddress'))})")


def simulate():
    iam = T("prod", "iam")
    role = o["prod_deploy_role_arn"]
    app = f"arn:aws:codedeploy:{REGION}:{ACCT['prod_account_id']}:application:{o['prod_app']}"
    tests_ = [("codedeploy:CreateDeployment", f"arn:aws:codedeploy:{REGION}:{ACCT['prod_account_id']}:deploymentgroup:{o['prod_app']}/production"),
              ("codedeploy:CreateDeployment", f"arn:aws:codedeploy:{REGION}:{ACCT['prod_account_id']}:deploymentgroup:other-app/production"),
              ("ec2:TerminateInstances", "*"), ("iam:CreateUser", "*"), ("s3:DeleteBucket", "*"),
              ("ssm:SendCommand", "*"), ("lambda:UpdateFunctionCode", "*"), ("codedeploy:GetApplication", app)]
    for act, res in tests_:
        r = iam.simulate_principal_policy(PolicySourceArn=role, ActionNames=[act], ResourceArns=[res])["EvaluationResults"][0]
        print(f"{r['EvalDecision']:<13} {act:<30} {res.split(':')[-1] if res != '*' else '*'}")


def intruder():
    """Someone other than the pipeline tries the production deploy role."""
    other = boto3.client("organizations").list_accounts()["Accounts"]
    dev = next(a["Id"] for a in other if a["Name"] == "development")
    c = boto3.client("sts").assume_role(RoleArn=f"arn:aws:iam::{dev}:role/OrganizationAccountAccessRole", RoleSessionName="trk201-other-admin")["Credentials"]
    dev_sts = boto3.client("sts", aws_access_key_id=c["AccessKeyId"], aws_secret_access_key=c["SecretAccessKey"], aws_session_token=c["SessionToken"])
    for who, client in (("an admin user in the tooling account (not the pipeline)", boto3.client("sts")),
                        ("an admin role in another member account", dev_sts)):
        try:
            client.assume_role(RoleArn=o["prod_deploy_role_arn"], RoleSessionName="not-the-pipeline")
            print(f"{who}: ASSUMED (unexpected)")
        except Exception as e:
            print(f"{who}: {type(e).__name__}: {str(e).split(':', 1)[-1].strip()[:110]}")


def explainer():
    lg = T("tooling", "logs")
    group = f"/aws/lambda/{o['explainer_function']}"
    found = []
    for st in lg.describe_log_streams(logGroupName=group, orderBy="LastEventTime", descending=True)["logStreams"][:5]:
        for e in lg.get_log_events(logGroupName=group, logStreamName=st["logStreamName"])["events"]:
            if '"build_explainer"' in e["message"]:
                found.append((e["timestamp"], json.loads(e["message"])["build_explainer"]))
    for _, x in sorted(found)[-1:]:  # the latest failed build
        print(json.dumps(x, indent=1))


def buildlog():
    cb = T("tooling", "codebuild")
    b = cb.batch_get_builds(ids=cb.list_builds_for_project(projectName=o["build_project"])["ids"][:1])["builds"][0]
    print(f"build {b['id'].split(':')[-1][:8]} {b['buildStatus']} commit {b.get('resolvedSourceVersion', '')[:7]}")
    for p in b["phases"]:
        msg = "; ".join(c.get("message", "") for c in p.get("contexts", []) if c.get("message"))
        print(f"  {p['phaseType']:<18} {p.get('phaseStatus', '-'):<10} {msg[:150]}")
    lg = b["logs"]
    if lg.get("streamName"):
        for e in T("tooling", "logs").get_log_events(logGroupName=lg["groupName"], logStreamName=lg["streamName"], limit=60)["events"][-30:]:
            print("   | " + e["message"].rstrip())


def actions():
    cp = T("tooling", "codepipeline")
    eid = cp.list_pipeline_executions(pipelineName=o["pipeline_name"], maxResults=1)["pipelineExecutionSummaries"][0]["pipelineExecutionId"]
    for d in cp.list_action_executions(pipelineName=o["pipeline_name"], filter={"pipelineExecutionId": eid})["actionExecutionDetails"]:
        od = d.get("output", {}).get("executionResult", {})
        print(f"{d['stageName']:<10} {d['actionName']:<24} {d['status']:<10} {ts(d.get('lastUpdateTime'))} {od.get('externalExecutionSummary', '')[:200]}")


CMDS = dict(actions=actions, buildlog=buildlog, status=status, version=version, connection=connection, packages=packages, tests=tests,
            prodtrail=prodtrail, simulate=simulate, intruder=intruder, explainer=explainer)

if __name__ == "__main__":
    a = sys.argv[1:]
    if a[0] == "approve":
        approve(a[1])
    elif a[0] == "evidence":
        import contextlib, io
        name, cmd, rest = a[1], a[2], a[3:]
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            approve(rest[0]) if cmd == "approve" else CMDS[cmd]()
        EVID.mkdir(exist_ok=True)
        text = f"# {name} · {cmd} · {datetime.now(timezone.utc):%Y-%m-%d %H:%M:%S} UTC\n" + buf.getvalue()
        (EVID / f"{name}.txt").write_text(text, encoding="utf-8")
        print(text)
    else:
        CMDS[a[0]]()
