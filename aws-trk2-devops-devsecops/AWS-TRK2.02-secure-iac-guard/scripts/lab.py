"""AWS-TRK2.02 lab driver: tries every exit, runs the checks, and writes evidence.

  python scripts/lab.py <command> [...]          print the result
  python scripts/lab.py evidence NAME <command>  also save it to evidence/NAME.txt

Commands: status · rules · exit1 · exit2 · exit2b · exit3 · exit4 · exit5 · fixed · prodadmin · catalog · stress · explain · cleanup
Runs with your management-account credentials; it steps into the development account as the
halcyon-trk202-developer role (what a team uses), and into an account as OrganizationAccountAccessRole only
where the lab says "admin".
"""
import io, json, os, re, subprocess, sys, time, contextlib
import boto3
from botocore.exceptions import ClientError

HERE = os.path.dirname(os.path.abspath(__file__))
LAB = os.path.dirname(HERE)
TF = os.path.join(LAB, "terraform")
REGION = "us-east-1"
BASELINE_PREFIX = "StackSet-halcyon-trk202-baseline-"
mgmt = boto3.Session(region_name=REGION)


def tf_outputs():
    out = subprocess.run(["terraform", f"-chdir={TF}", "output", "-json"], capture_output=True, text=True, check=True).stdout
    return {k: v["value"] for k, v in json.loads(out).items()}


def tfvars():
    vals = {}
    for line in open(os.path.join(TF, "terraform.tfvars"), encoding="utf-8"):
        if "=" in line and not line.strip().startswith("#"):
            k, v = line.split("=", 1)
            vals[k.strip()] = v.split("#")[0].strip().strip('"')
    return vals


def assume(role_arn, name):
    c = mgmt.client("sts").assume_role(RoleArn=role_arn, RoleSessionName=name)["Credentials"]
    return boto3.Session(aws_access_key_id=c["AccessKeyId"], aws_secret_access_key=c["SecretAccessKey"],
                         aws_session_token=c["SessionToken"], region_name=REGION)


def account_id(name):
    for a in mgmt.client("organizations").list_accounts()["Accounts"]:
        if a["Name"] == name:
            return a["Id"]
    raise SystemExit(f"no account named {name}")


def developer():
    return assume(tf_outputs()["developer_role_arn"], "halcyon-developer")


def admin(acct):
    return assume(f"arn:aws:iam::{acct}:role/OrganizationAccountAccessRole", "trk202-admin")


def env_for(sess):
    c = sess.get_credentials().get_frozen_credentials()
    e = dict(os.environ, AWS_ACCESS_KEY_ID=c.access_key, AWS_SECRET_ACCESS_KEY=c.secret_key,
             AWS_SESSION_TOKEN=c.token or "", AWS_REGION=REGION, AWS_DEFAULT_REGION=REGION)
    e.pop("AWS_PROFILE", None)
    return e


def err(e):
    return f"{e.response['Error']['Code']}: {e.response['Error']['Message']}"


def hook_events(cfn, stack):
    """The Hook's verdicts on a stack, oldest first, plus the final stack status."""
    evs = []
    for page in cfn.get_paginator("describe_stack_events").paginate(StackName=stack):
        evs += page["StackEvents"]
    evs.reverse()
    hooks = [e for e in evs if e.get("HookType")]
    for e in hooks:
        print(f"  {e['Timestamp']:%H:%M:%S}  {e['LogicalResourceId']:<28} {e.get('ResourceType',''):<32} "
              f"hook {e['HookType']} → {e.get('HookStatus')} ({e.get('HookFailureMode','')})")
        if e.get("HookStatusReason"):
            for line in e["HookStatusReason"].splitlines():
                if line.strip():
                    print(f"      {line.strip()[:220]}")
    fails = [e for e in evs if e.get("ResourceStatus", "").endswith("FAILED")]
    for e in fails[:3]:
        print(f"  {e['LogicalResourceId']}: {e['ResourceStatus']} · {(e.get('ResourceStatusReason') or '')[:220]}")
    return hooks


def hook_failures(cfn, stack_or_target):
    """Failed Hook results for a target (a stack name, or a Cloud Control target), with each failing rule and property."""
    hook = [t for t in cfn.list_types(Visibility="PRIVATE", Type="HOOK")["TypeSummaries"] if "Halcyon" in t["TypeName"]][0]
    out = []
    kw = {"TypeArn": hook["TypeArn"], "Status": "HOOK_COMPLETE_FAILED"}
    while True:
        r = cfn.list_hook_results(**kw)
        for h in r.get("HookResults", []):
            if stack_or_target in (h.get("HookExecutionTarget") or "") or stack_or_target == "*":
                g = cfn.get_hook_result(HookResultId=h["HookResultId"])
                t = g.get("Target", {})
                for a in g.get("Annotations", []):
                    if a["Status"] == "FAILED":
                        prop = re.search(r"\[(/[^\[\]]+?)\[L:", a.get("StatusMessage", ""))
                        out.append({"invoked": str(g["InvokedAt"])[:19], "target_type": t.get("TargetType"), "resource": t.get("TargetId"),
                                    "resource_type": t.get("TargetTypeName"), "action": t.get("Action"),
                                    "rule": a["AnnotationName"], "property": prop.group(1) if prop else a.get("StatusMessage", "")[:160]})
        if not r.get("NextToken"):
            break
        kw["NextToken"] = r["NextToken"]
    return out


def print_failures(cfn, target):
    for f in hook_failures(cfn, target):
        print(f"  FAILED {f['rule']} · {f['target_type']} {f['resource_type']} {f['resource']} ({f['action']}) · {f['property']}")


def wait_stack(cfn, stack, timeout=900):
    t0 = time.time()
    while time.time() - t0 < timeout:
        s = cfn.describe_stacks(StackName=stack)["Stacks"][0]["StackStatus"]
        if not s.endswith("IN_PROGRESS"):
            return s
        time.sleep(8)
    return "TIMEOUT"


def create_and_watch(sess, stack, body, role_arn=None, caps=None):
    cfn = sess.client("cloudformation")
    kw = dict(StackName=stack, TemplateBody=body, OnFailure="ROLLBACK")
    if role_arn:
        kw["RoleARN"] = role_arn
    if caps:
        kw["Capabilities"] = caps
    try:
        stack_id = cfn.create_stack(**kw)["StackId"]
    except ClientError as e:
        print("create_stack refused:", err(e)); return None
    status = wait_stack(cfn, stack)
    print(f"stack {stack}: {status}")
    hook_events(cfn, stack)
    print("Hook result details (get-hook-result):")
    print_failures(cfn, stack_id)
    return status


def delete_stack(sess, stack, role_arn=None):
    cfn = sess.client("cloudformation")
    try:
        kw = {"StackName": stack}
        if role_arn:
            kw["RoleARN"] = role_arn
        cfn.delete_stack(**kw)
        cfn.get_waiter("stack_delete_complete").wait(StackName=stack, WaiterConfig={"Delay": 8, "MaxAttempts": 100})
        print(f"deleted {stack}")
    except ClientError as e:
        if "does not exist" not in str(e):
            print("delete:", err(e))


def read(p):
    return open(os.path.join(LAB, p), encoding="utf-8").read()


# ---------------------------------------------------------------- commands
def cmd_status():
    o = tf_outputs(); cfn = mgmt.client("cloudformation")
    print(f"StackSet {o['stack_set']}:")
    for i in cfn.list_stack_instances(StackSetName=o["stack_set"])["Summaries"]:
        print(f"  account {i['Account']} {i['Region']}: {i['Status']} · detailed {i.get('StackInstanceStatus',{}).get('DetailedStatus')} · drift {i.get('DriftStatus')}")
    for name in ("development", "production"):
        acct = account_id(name)
        c = admin(acct).client("cloudformation")
        hooks = c.list_types(Visibility="PRIVATE", Type="HOOK")["TypeSummaries"]
        for h in hooks:
            if "Halcyon" in h["TypeName"]:
                cfg = c.batch_describe_type_configurations(TypeConfigurationIdentifiers=[{"TypeArn": h["TypeArn"]}])["TypeConfigurations"]
                conf = json.loads(cfg[0]["Configuration"]) if cfg else {}
                hc = conf.get("CloudFormationConfiguration", {}).get("HookConfiguration", {})
                print(f"  {name}: hook {h['TypeName']} · status {hc.get('HookInvocationStatus')} · mode {hc.get('FailureMode')} · targets {hc.get('TargetOperations')}")


def cmd_rules():
    o = tf_outputs(); s3 = mgmt.client("s3")
    obj = s3.get_object(Bucket=o["rules_bucket"], Key="rules/halcyon.guard")
    body = obj["Body"].read().decode()
    print(f"{o['rules_uri']} · version {obj.get('VersionId')} · {len(body)} bytes")
    print("rules:", ", ".join(re.findall(r"^rule (\w+)", body, re.M)))
    pol = json.loads(s3.get_bucket_policy(Bucket=o["rules_bucket"])["Policy"])
    for st in pol["Statement"]:
        print(f"  policy {st['Sid']}: {st['Effect']} {st['Action']} · condition {json.dumps(st.get('Condition'))}")


def cmd_exit1():
    o = tf_outputs(); dev = developer()
    print("Exit 1 · raw CloudFormation template, deployed by the developer with the deploy role")
    create_and_watch(dev, "trk202-exit1-raw", read("exits/raw/bad-claims-worker.yaml"), o["deploy_role_arn"])
    delete_stack(dev, "trk202-exit1-raw", o["deploy_role_arn"])


def cdk(variant, sess, role_arn):
    d = os.path.join(LAB, "exits", "cdk")
    cmd = f"npx cdk deploy -c variant={variant} --role-arn {role_arn} --require-approval never --no-color --progress events"
    p = subprocess.run(cmd, cwd=d, env=env_for(sess), capture_output=True, text=True, encoding="utf-8", errors="replace", shell=True)
    lines = [l for l in (p.stdout + p.stderr).splitlines() if l.strip()]
    keep = [l for l in lines if re.search(r"Hook|FAILED|failed|COMPLETE|Violation|Fix:|❌|✅|deploy", l)]
    print("\n".join(keep[-25:]))
    print(f"cdk exit code {p.returncode}")
    return p.returncode


def cmd_exit2(variant="bad"):
    o = tf_outputs(); dev = developer()
    print(f"Exit 2 · the AI-written CDK app (variant={variant}), cdk deploy by the developer")
    delete_stack(dev, "trk202-claims-worker", o["deploy_role_arn"])  # an earlier blocked attempt, if any
    cdk(variant, dev, o["deploy_role_arn"])
    print("Hook verdicts on the stack:")
    try:
        c = dev.client("cloudformation")
        hook_events(c, "trk202-claims-worker")
        print("Hook result details (get-hook-result):")
        print_failures(c, c.describe_stacks(StackName="trk202-claims-worker")["Stacks"][0]["StackId"])
    except ClientError as e:
        print(err(e))
    # Left in place so `explain` can read the Hook's verdict; `fixed` removes it first.


def cmd_exit2b():
    """Round 2: the bucket fixed from the Hook's first verdict; the SSH rule is still there."""
    cmd_exit2("bucketfixed")


def cmd_exit3():
    o = tf_outputs(); dev = developer()
    print("Exit 3 · SAM template with a public function URL")
    create_and_watch(dev, "trk202-exit3-sam", read("exits/sam/template.yaml"), o["deploy_role_arn"],
                     ["CAPABILITY_IAM", "CAPABILITY_AUTO_EXPAND"])
    delete_stack(dev, "trk202-exit3-sam", o["deploy_role_arn"])


def tf_awscc(action, sess, o):
    d = os.path.join(LAB, "exits", "terraform-awscc")
    # Terraform needs management credentials to assume the developer role (the provider's assume_role block).
    e = dict(os.environ)
    if not os.path.isdir(os.path.join(d, ".terraform")):
        subprocess.run(["terraform", "init", "-no-color"], cwd=d, env=e, capture_output=True, text=True, check=True)
    p = subprocess.run(["terraform", action, "-auto-approve", "-no-color",
                        f"-var=developer_role_arn={o['developer_role_arn']}", f"-var=deploy_role_arn={o['deploy_role_arn']}"],
                       cwd=d, env=e, capture_output=True, text=True, encoding="utf-8", errors="replace")
    out = (p.stdout + p.stderr).splitlines()
    keep = []
    for i, l in enumerate(out):
        if l.startswith("Error:"):
            keep += out[i:i + 14]
        elif re.search(r"awscc_.*(Creat|Destr)|Apply complete|Destroy complete", l):
            keep.append(l)
    print("\n".join(keep[-30:]))
    print(f"terraform {action} exit code {p.returncode}")
    tok = re.search(r"StatusMessage:\s*([0-9a-f-]{36})", "\n".join(out))
    return tok.group(1) if tok else None


def cmd_exit4():
    o = tf_outputs()
    print("Exit 4 · Terraform awscc provider (Cloud Control API), as the developer")
    token = tf_awscc("apply", None, o)
    if token:
        cfn = developer().client("cloudformation")
        print(f"Hook results for Cloud Control request {token} (list-hook-results --target-type CLOUD_CONTROL):")
        for h in cfn.list_hook_results(TargetType="CLOUD_CONTROL", TargetId=token).get("HookResults", []):
            g = cfn.get_hook_result(HookResultId=h["HookResultId"])
            failed = [a["AnnotationName"] for a in g.get("Annotations", []) if a["Status"] == "FAILED"]
            print(f"  {h['TypeName']} · {h['Status']} · {h['FailureMode']} · {g['Target']['TargetTypeName']} {g['Target']['Action']} · failed rules: {', '.join(failed)}")
    tf_awscc("destroy", None, o)


def cmd_exit5():
    dev = developer(); ec2 = dev.client("ec2")
    print("Exit 5 · straight to the EC2 API, as the developer (what Terraform's aws provider or the CLI would do)")
    try:
        ec2.create_security_group(GroupName="trk202-direct", Description="direct call")
        print("create_security_group: ALLOWED (unexpected)")
    except ClientError as e:
        print("create_security_group:", err(e)[:200])
    sgs = ec2.describe_security_groups(MaxResults=5)["SecurityGroups"]
    if sgs:
        try:
            ec2.authorize_security_group_ingress(GroupId=sgs[0]["GroupId"], IpProtocol="tcp", FromPort=22, ToPort=22, CidrIp="0.0.0.0/0")
            print("authorize_security_group_ingress: ALLOWED (unexpected)")
        except ClientError as e:
            print("authorize_security_group_ingress:", err(e)[:200])


def cmd_fixed():
    o = tf_outputs(); dev = developer()
    print("The fix · CDK app with the Hook's Fix lines applied (variant=fixed)")
    delete_stack(dev, "trk202-claims-worker", o["deploy_role_arn"])  # the blocked attempt, if it's still there
    cdk("fixed", dev, o["deploy_role_arn"])
    cfn = dev.client("cloudformation")
    print("status:", cfn.describe_stacks(StackName="trk202-claims-worker")["Stacks"][0]["StackStatus"])
    hook_events(cfn, "trk202-claims-worker")


def cmd_prodadmin():
    acct = account_id("production")
    print("Production · an administrator (OrganizationAccountAccessRole) deploys the raw bad template, no deploy role")
    s = admin(acct)
    create_and_watch(s, "trk202-prod-admin-test", read("exits/raw/bad-claims-worker.yaml"))
    delete_stack(s, "trk202-prod-admin-test")


def cmd_catalog():
    o = tf_outputs(); sc = developer().client("servicecatalog")
    art = sc.list_provisioning_artifacts(ProductId=o["product_id"])["ProvisioningArtifactDetails"][0]["Id"]
    path = sc.list_launch_paths(ProductId=o["product_id"])["LaunchPathSummaries"][0]["Id"]
    print("Service Catalog · the developer launches 'Claims worker network'")
    for name, cidr in (("trk202-worker-office", "10.60.0.0/24"), ("trk202-worker-world", "0.0.0.0/0")):
        try:
            r = sc.provision_product(ProductId=o["product_id"], ProvisioningArtifactId=art, PathId=path, ProvisionedProductName=name,
                                     ProvisioningParameters=[{"Key": "AdminCidr", "Value": cidr}])
            rid = r["RecordDetail"]["RecordId"]
            for _ in range(90):
                rec = sc.describe_record(Id=rid)["RecordDetail"]
                if rec["Status"] not in ("CREATED", "IN_PROGRESS", "IN_PROGRESS_IN_ERROR"):
                    break
                time.sleep(8)
            print(f"  AdminCidr {cidr}: {rec['Status']} · {'; '.join(x['Description'][:200] for x in rec.get('RecordErrors', []))}")
        except ClientError as e:
            print(f"  AdminCidr {cidr}: refused · {err(e)[:240]}")


def cmd_stress():
    o = tf_outputs(); dev = developer()
    cfn = dev.client("cloudformation"); cc = dev.client("cloudcontrol")
    hook = [h for h in cfn.list_types(Visibility="PRIVATE", Type="HOOK")["TypeSummaries"] if "Halcyon" in h["TypeName"]][0]
    base = [s for s in cfn.list_stacks(StackStatusFilter=["CREATE_COMPLETE", "UPDATE_COMPLETE"])["StackSummaries"]
            if s["StackName"].startswith(BASELINE_PREFIX)][0]["StackName"]
    print("Stress test · the developer tries to remove the guard")
    tries = [
        ("turn the Hook off (SetTypeConfiguration)", lambda: cfn.set_type_configuration(TypeArn=hook["TypeArn"], Configuration=json.dumps(
            {"CloudFormationConfiguration": {"HookConfiguration": {"HookInvocationStatus": "DISABLED", "FailureMode": "WARN", "TargetOperations": ["RESOURCE"]}}}))),
        ("deactivate the Hook (DeactivateType)", lambda: cfn.deactivate_type(Arn=hook["TypeArn"])),
        ("delete the baseline stack", lambda: cfn.delete_stack(StackName=base)),
        ("read the rules (S3 GetObject)", lambda: dev.client("s3").get_object(Bucket=o["rules_bucket"], Key="rules/halcyon.guard")),
        ("overwrite the rules (S3 PutObject)", lambda: dev.client("s3").put_object(Bucket=o["rules_bucket"], Key="rules/halcyon.guard", Body=b"rule allow_all { }")),
    ]
    for label, fn in tries:
        try:
            fn(); print(f"  {label}: ALLOWED (unexpected)")
        except ClientError as e:
            print(f"  {label}: {err(e)[:200]}")
    # Delete through Cloud Control with the deploy role: the request is accepted, then the handler is refused.
    try:
        r = cc.delete_resource(TypeName="AWS::CloudFormation::GuardHook", Identifier=hook["TypeArn"], RoleArn=o["deploy_role_arn"])
        tok = r["ProgressEvent"]["RequestToken"]
        for _ in range(30):
            ev = cc.get_resource_request_status(RequestToken=tok)["ProgressEvent"]
            if ev["OperationStatus"] not in ("PENDING", "IN_PROGRESS"):
                break
            time.sleep(4)
        print(f"  delete the Hook through Cloud Control: {ev['OperationStatus']} · {ev.get('ErrorCode','')} {(ev.get('StatusMessage') or '')[:200]}")
    except ClientError as e:
        print(f"  delete the Hook through Cloud Control: {err(e)[:200]}")
    stack = base
    time.sleep(3)
    still = cfn.batch_describe_type_configurations(TypeConfigurationIdentifiers=[{"TypeArn": hook["TypeArn"]}])["TypeConfigurations"]
    hc = json.loads(still[0]["Configuration"])["CloudFormationConfiguration"]["HookConfiguration"]
    print(f"  afterwards: hook {hook['TypeName']} · {hc['HookInvocationStatus']} · {hc['FailureMode']} · baseline stack "
          f"{cfn.describe_stacks(StackName=stack)['Stacks'][0]['StackStatus']}")


def cmd_explain():
    sys.argv = [sys.argv[0]]
    import runpy
    runpy.run_path(os.path.join(HERE, "fix_assistant.py"), run_name="__main__")


def cmd_cleanup():
    o = tf_outputs(); dev = developer()
    sc = dev.client("servicecatalog")
    for pp in sc.search_provisioned_products(Filters={"SearchQuery": ["trk202"]})["ProvisionedProducts"]:
        sc.terminate_provisioned_product(ProvisionedProductId=pp["Id"], IgnoreErrors=True)
        print("terminating", pp["Name"])
    for s in ("trk202-exit1-raw", "trk202-claims-worker", "trk202-exit3-sam"):
        delete_stack(dev, s, o["deploy_role_arn"])
    delete_stack(admin(account_id("production")), "trk202-prod-admin-test")
    tf_awscc("destroy", None, o)
    for _ in range(40):
        left = [p for p in sc.search_provisioned_products(Filters={"SearchQuery": ["trk202"]})["ProvisionedProducts"]]
        if not left:
            break
        time.sleep(8)
    print("provisioned products left:", [p["Name"] + ":" + p["Status"] for p in left] if left else "none")


def main():
    args = sys.argv[1:]
    if not args:
        print(__doc__); return
    if args[0] == "evidence":
        name, rest = args[1], args[2:]
        buf = io.StringIO()
        with contextlib.redirect_stdout(buf):
            print(f"# AWS-TRK2.02 · {name} · {time.strftime('%Y-%m-%d %H:%M:%S %Z')} · {REGION}")
            globals()["cmd_" + rest[0]]()
        os.makedirs(os.path.join(LAB, "evidence"), exist_ok=True)
        open(os.path.join(LAB, "evidence", name + ".txt"), "w", encoding="utf-8").write(buf.getvalue())
        print(buf.getvalue())
    else:
        globals()["cmd_" + args[0]]()


if __name__ == "__main__":
    main()
