"""AWS-TRK2.05 lab driver.

  python scripts/lab.py <command>

Commands
  model build <name>       qwen3-1.7b or qwen2.5-0.5b: build, score and register an open model (CodeBuild, about 5 minutes)
  model list               every registered model, its score and who may use it
  model approve <n>        a person approves version n (the console does the same)
  model host <n>           put version n on a SageMaker endpoint; refused unless it's approved
  prompt publish <n>       make prompts/v<n>.txt the draft, and publish it as the next version
  release <version>        run the pipeline for a prompt version: evaluate, then deploy
  status                   which agent version and which prompt version customers get
  ask                      three claims to the production agent: a small one, a suspicious one, one with receipts
  recall                   what the agent remembers about the last claim
  rollback <version>       point production back at an earlier agent version
  flow                     publish the Flow and send two claims through it
  judge                    ask a model on Amazon Bedrock to judge the agent's reasons
  browser                  open a page in the managed browser and save a picture of it
  drift                    did the mix of routes move from prompt 1 to prompts 2 and 3?
  fair                     the same claims in simple English, do they get the same route?
  cleanup                  delete what Terraform doesn't know about
"""
import csv, io, json, os, pathlib, subprocess, sys, time, uuid
from concurrent.futures import ThreadPoolExecutor
import boto3
from botocore.exceptions import ClientError

LAB = pathlib.Path(__file__).resolve().parents[1]
sys.path[:0] = [str(LAB / "app" / "agent"), str(LAB / "app" / "eval")]
OUT = {k: v["value"] for k, v in json.loads(subprocess.run(["terraform", f"-chdir={LAB}/terraform", "output", "-json"],
       capture_output=True, text=True, check=True).stdout).items()}
REGION = "us-east-1"
S = boto3.Session(region_name=REGION)
agent, control, core, sm, cb, s3 = (S.client(n) for n in ("bedrock-agent", "bedrock-agentcore-control", "bedrock-agentcore", "sagemaker", "codebuild", "s3"))
NAME, BUCKET, RUNTIME = OUT["name"], OUT["bucket"], OUT["runtime_id"]
MODELS = {"qwen3-1.7b": "https://huggingface.co/Qwen/Qwen3-1.7B-GGUF/resolve/main/Qwen3-1.7B-Q8_0.gguf",
          "qwen2.5-0.5b": "https://huggingface.co/Qwen/Qwen2.5-0.5B-Instruct-GGUF/resolve/main/qwen2.5-0.5b-instruct-q4_k_m.gguf"}
LAST = LAB / "terraform" / ".build" / "last.json"
say = lambda *a: print(" ", *a, flush=True)


def build_log(build, only=lambda line: True):
    logs = build["logs"]
    for e in S.client("logs").get_log_events(logGroupName=logs["groupName"], logStreamName=logs["streamName"], startFromHead=True)["events"]:
        line = e["message"].rstrip()
        if line and not line.startswith("[Container]") and only(line):
            say(line.strip())


def packages():
    got = [p for page in sm.get_paginator("list_model_packages").paginate(ModelPackageGroupName=OUT["model_group"]) for p in page["ModelPackageSummaryList"]]
    return sorted((sm.describe_model_package(ModelPackageName=p["ModelPackageArn"]) for p in got), key=lambda d: d["ModelPackageVersion"])


def model(action, arg="qwen3-1.7b"):
    if action == "build":
        env = {"MODEL_URL": MODELS[arg], "MODEL_NAME": arg, "TAG": f"{arg}-{int(time.time())}", "PROMPT_FILE": "v1.txt"}
        b = cb.start_build(projectName=f"{NAME}-model", environmentVariablesOverride=[{"name": k, "value": v} for k, v in env.items()])["build"]
        t0 = time.time()
        while b["buildStatus"] == "IN_PROGRESS":
            time.sleep(10)
            b = cb.batch_get_builds(ids=[b["id"]])["builds"][0]
        say(f"{env['MODEL_NAME']}: build {b['buildStatus']} after {(time.time() - t0) / 60:.1f} minutes")
        build_log(b, (lambda l: any(w in l for w in ("ok   ", "WRONG", "routes:", "correct", "GATE", "registered", "Error", "rror:"))) if b["buildStatus"] == "SUCCEEDED" else lambda l: True)
    elif action == "list":
        for p in packages():
            m = p["CustomerMetadataProperties"]
            say(f"version {p['ModelPackageVersion']}  {m['name']:12} {float(m['accuracy']):4.0%} correct  gate {m['gate']:6}  {p['ModelApprovalStatus']}")
    elif action == "approve":
        p = next(p for p in packages() if p["ModelPackageVersion"] == int(arg))
        sm.update_model_package(ModelPackageArn=p["ModelPackageArn"], ModelApprovalStatus="Approved", ApprovalDescription="Score reviewed")
        say(f"version {arg} is approved")
    elif action == "host":
        p = next(p for p in packages() if p["ModelPackageVersion"] == int(arg))
        m = p["CustomerMetadataProperties"]
        if p["ModelApprovalStatus"] != "Approved":
            raise SystemExit(f"  REFUSED: version {arg} ({m['name']}, {float(m['accuracy']):.0%}) is {p['ModelApprovalStatus']}. Only an approved model may be hosted.")
        n = f"{NAME}-v{arg}"
        sm.create_model(ModelName=n, ExecutionRoleArn=OUT["model_role"], Containers=[{"ModelPackageName": p["ModelPackageArn"]}])
        sm.create_endpoint_config(EndpointConfigName=n, ProductionVariants=[{"VariantName": "main", "ModelName": n, "InstanceType": "ml.c5.xlarge", "InitialInstanceCount": 1}])
        have = [e["EndpointName"] for e in sm.list_endpoints(NameContains=NAME)["Endpoints"]]
        (sm.update_endpoint if NAME in have else sm.create_endpoint)(EndpointName=NAME, EndpointConfigName=n)
        t0 = time.time()
        while (st := sm.describe_endpoint(EndpointName=NAME))["EndpointStatus"] in ("Creating", "Updating"):
            time.sleep(10)
        say(f"endpoint {NAME}: {st['EndpointStatus']} after {(time.time() - t0) / 60:.1f} minutes, serving {m['name']} (version {arg}) {st.get('FailureReason', '')}")


def prompt(action, n):
    d = agent.get_prompt(promptIdentifier=OUT["prompt_id"])
    v = d["variants"]
    v[0]["templateConfiguration"]["text"]["text"] = (LAB / "prompts" / f"v{n}.txt").read_text(encoding="utf-8")
    agent.update_prompt(promptIdentifier=OUT["prompt_id"], name=d["name"], description=d["description"], defaultVariant=d["defaultVariant"], variants=v)
    r = agent.create_prompt_version(promptIdentifier=OUT["prompt_id"], description={"1": "Baseline", "2": "Friendlier and faster", "3": "Friendlier, with the rules kept"}.get(n, "Edited"))
    say(f"prompts/v{n}.txt is published as version {r['version']}. Nobody uses it yet: production still runs prompt version {live()[1]}")


def live():
    e = control.get_agent_runtime_endpoint(agentRuntimeId=RUNTIME, endpointName="production")
    r = control.get_agent_runtime(agentRuntimeId=RUNTIME, agentRuntimeVersion=e["liveVersion"])
    return e["liveVersion"], r["environmentVariables"]["PROMPT_VERSION"]


def status():
    v, p = live()
    say(f"production: agent version {v}, prompt version {p}, model {OUT['model']} on {OUT['backend']}")
    for r in sorted(control.list_agent_runtime_versions(agentRuntimeId=RUNTIME)["agentRuntimes"], key=lambda r: int(r["agentRuntimeVersion"])):
        d = control.get_agent_runtime(agentRuntimeId=RUNTIME, agentRuntimeVersion=r["agentRuntimeVersion"])
        say(f"  agent version {r['agentRuntimeVersion']}  prompt version {d['environmentVariables']['PROMPT_VERSION']}  {d['status']}{'   <- production' if r['agentRuntimeVersion'] == v else ''}")


def release(version):
    cp = S.client("codepipeline")
    say(f"before: agent version {live()[0]}, prompt version {live()[1]}")
    x = cp.start_pipeline_execution(name=OUT["pipeline"], variables=[{"name": "PROMPT_VERSION", "value": version}])["pipelineExecutionId"]
    time.sleep(6)  # the new run takes a moment to show up
    t0, seen = time.time(), {}
    while True:
        time.sleep(5)
        try:
            st = cp.get_pipeline_execution(pipelineName=OUT["pipeline"], pipelineExecutionId=x)["pipelineExecution"]["status"]
        except ClientError:
            continue
        for a in reversed(cp.list_action_executions(pipelineName=OUT["pipeline"], filter={"pipelineExecutionId": x})["actionExecutionDetails"]):
            if a["status"] != "InProgress" and a["stageName"] not in seen:
                seen[a["stageName"]] = a["status"]
                say(f"{time.time() - t0:4.0f} s  {a['stageName']:9} {a['status']}")
                b = a.get("output", {}).get("executionResult", {}).get("externalExecutionId")
                if b and a["stageName"] != "Source":  # the source step has a file version here, not a build
                    build_log(cb.batch_get_builds(ids=[b])["builds"][0], lambda l: any(w in l for w in ("WRONG", "routes:", "correct", "GATE", "agent version", "Error", "rror:", "didn't answer")))
        if st not in ("InProgress",):
            break
    if "Deploy" not in seen:
        say("           Deploy    never started")
    say(f"pipeline {st}. Now: agent version {live()[0]}, prompt version {live()[1]}")


def call(body, session=None):
    session = session or f"claim-{uuid.uuid4()}"
    r = core.invoke_agent_runtime(agentRuntimeArn=OUT["runtime_arn"], qualifier="production", runtimeSessionId=session, payload=json.dumps(body).encode())
    return json.loads(r["response"].read()), session


def ask():
    for c in ({"claim_id": "H-1001", "text": "Hail left small dents on the bonnet. Four photos. Quote 640 dollars."},
              {"claim_id": "H-1002", "text": "The camera receipt is dated two weeks after the day the camera was stolen. 850 dollars."},
              {"claim_id": "H-1003", "text": "Storm damage to the garage roof.", "receipts": [1450.25, 880.50, 120]}):
        t0 = time.time()
        r, session = call(c)
        say(f"{c['claim_id']}  {c['text']}")
        say(f"        -> {r['route']}  ({r['reason']})" + (f"  receipts total {r['receipts_total']}" if "receipts_total" in r else "") + f"  prompt {r['prompt_version']}, {time.time() - t0:.1f} s")
    LAST.write_text(json.dumps({"claim_id": c["claim_id"], "session": session}))


def recall():
    last = json.loads(LAST.read_text())
    r, _ = call({"claim_id": last["claim_id"], "recall": last["session"]})
    say(f"a new session asks about {last['claim_id']}:")
    for m in r["remembers"]:
        say("  ", m)


def rollback(version):
    t0, was = time.time(), live()
    control.update_agent_runtime_endpoint(agentRuntimeId=RUNTIME, endpointName="production", agentRuntimeVersion=version)
    while (e := control.get_agent_runtime_endpoint(agentRuntimeId=RUNTIME, endpointName="production"))["status"] != "READY" or e["liveVersion"] != version:
        time.sleep(2)
    say(f"production moved from agent version {was[0]} (prompt {was[1]}) to {live()[0]} (prompt {live()[1]}) in {time.time() - t0:.0f} s. Nothing was rebuilt")


def flow():
    f = OUT["flow_id"]
    agent.prepare_flow(flowIdentifier=f)
    while agent.get_flow(flowIdentifier=f)["status"] == "Preparing":
        time.sleep(2)
    d = agent.get_flow(flowIdentifier=f)
    say(f"flow {d['name']}: {d['status']} {[v['message'] for v in d.get('validations', [])] or ''}")
    v = agent.create_flow_version(flowIdentifier=f)["version"]
    a = next((a for a in agent.list_flow_aliases(flowIdentifier=f)["flowAliasSummaries"] if a["name"] == "production"), None)
    route = [{"flowVersion": v}]
    a = agent.update_flow_alias(flowIdentifier=f, aliasIdentifier=a["id"], name="production", routingConfiguration=route) if a else agent.create_flow_alias(flowIdentifier=f, name="production", routingConfiguration=route)
    say(f"published as version {v}; the alias 'production' points at it")
    for t in ("Hail left small dents on the bonnet. Four photos. Quote 640 dollars.", "The repair invoice comes from a garage that closed three years ago. 780 dollars."):
        r = S.client("bedrock-agent-runtime").invoke_flow(flowIdentifier=f, flowAliasIdentifier=a["id"], inputs=[{"nodeName": "Claim", "nodeOutputName": "document", "content": {"document": t}}])
        for e in r["responseStream"]:
            if "flowOutputEvent" in e:
                say(f"{t}\n      -> left by the door {e['flowOutputEvent']['nodeName']} with {e['flowOutputEvent']['content']['document']}")


def judge():
    q = "You judge an insurance triage agent. Is this reason a fair explanation for the route? Claim: camera receipt dated after the theft. Route: FRAUD_REVIEW. Reason: the dates don't match. Answer 1-5."
    try:
        r = S.client("bedrock-runtime", config=boto3.session.Config(retries={"max_attempts": 1})).converse(modelId=OUT["judge_model"], messages=[{"role": "user", "content": [{"text": q}]}])
        say("judge:", r["output"]["message"]["content"][0]["text"])
    except ClientError as e:
        say(f"judge {OUT['judge_model']}: {e.response['Error']['Code']} - {e.response['Error']['Message']}")
        say("the gate doesn't need the judge: its score comes from code and golden claims")


def browser():
    b = "aws.browser.v1"
    x = core.start_browser_session(browserIdentifier=b, name="check-the-weather", sessionTimeoutSeconds=180, viewPort={"width": 1280, "height": 720})
    say(f"managed browser session {x['sessionId']} started")
    act = lambda **a: core.invoke_browser(browserIdentifier=b, sessionId=x["sessionId"], action=a)["result"]
    try:
        time.sleep(3)
        act(keyShortcut={"keys": ["ctrl", "l"]})
        act(keyType={"text": "https://www.weather.gov/safety/hail"})
        act(keyPress={"key": "enter"})
        time.sleep(8)
        r = act(screenshot={"format": "PNG"})["screenshot"]
        p = LAB / "terraform" / ".build" / "browser.png"
        p.write_bytes(r["data"])
        say(f"picture saved: {p.name}, {len(r['data']) // 1024} KB. The page ran in AWS, not on this computer")
    finally:
        core.stop_browser_session(browserIdentifier=b, sessionId=x["sessionId"])
        say("session stopped")


def read(key):
    return s3.get_object(Bucket=BUCKET, Key=key)["Body"].read().decode()


def drift():
    """The gate saved the route of every golden claim, per prompt version. Did the mix of routes move from version 1?"""
    from measures import drift as measure
    routes = {v: [r["route"] for r in csv.DictReader(io.StringIO(read(f"scores/routes-{v}.csv")))] for v in ("1", "2", "3")}
    for v in ("2", "3"):
        size, moved = measure(routes["1"], routes[v])
        say(f"prompt {v} against prompt 1: the mix moved by {size:.0%} (allowed: 20%)  {'DRIFT' if size > 0.2 else 'ok'}")
        for r, x in moved.items():
            say(f"    {r:13} {routes['1'].count(r):2} -> {routes[v].count(r):2} of {len(routes[v])}  ({x:+.0%})")


def fair():
    """The same 24 claims, once as written and once in simple English. Does the wording change who gets the fast track?"""
    from measures import fairness
    from triage import triage
    tpl = agent.get_prompt(promptIdentifier=OUT["prompt_id"], promptVersion=live()[1])["variants"][0]["templateConfiguration"]["text"]["text"]
    rows = [json.loads(x) for f in ("claims.jsonl", "claims_simple.jsonl") for x in (LAB / "app" / "eval" / f).read_text(encoding="utf-8").splitlines()]
    with ThreadPoolExecutor(2) as ex:
        got = list(ex.map(lambda r: triage(tpl, r["text"], OUT["backend"], OUT["model"])[0], rows))
    n = len(rows) // 2
    changed = [(rows[i]["id"], got[i], got[i + n]) for i in range(n) if got[i] != got[i + n]]
    say(f"same route in both wordings: {n - len(changed)} of {n}. Different: {changed or 'none'}")
    m = fairness([(int(i >= n), int(r["expected"] == "FAST_TRACK"), int(g == "FAST_TRACK")) for i, (r, g) in enumerate(zip(rows, got))])
    for k, what in (("DPPL", "share that got the fast track"), ("AD", "share answered correctly"), ("RD", "fast-track claims that got the fast track")):
        say(f"{k:5} {m[k]:+.2f}  as written minus simple English: {what}")


def cleanup():
    for e in sm.list_endpoints(NameContains=NAME)["Endpoints"]:
        sm.delete_endpoint(EndpointName=e["EndpointName"]); say("deleted endpoint", e["EndpointName"])
    for c in sm.list_endpoint_configs(NameContains=NAME)["EndpointConfigs"]:
        sm.delete_endpoint_config(EndpointConfigName=c["EndpointConfigName"])
    for m in sm.list_models(NameContains=NAME)["Models"]:
        sm.delete_model(ModelName=m["ModelName"])
    for p in packages():
        sm.delete_model_package(ModelPackageName=p["ModelPackageArn"]); say("deleted model package", p["ModelPackageVersion"])
    f = OUT["flow_id"]
    for a in agent.list_flow_aliases(flowIdentifier=f)["flowAliasSummaries"]:
        if a["name"] == "production":
            agent.delete_flow_alias(flowIdentifier=f, aliasIdentifier=a["id"]); say("deleted flow alias production")
    for v in agent.list_flow_versions(flowIdentifier=f)["flowVersionSummaries"]:
        if v["version"] != "DRAFT":
            agent.delete_flow_version(flowIdentifier=f, flowVersion=v["version"])
    logs = S.client("logs")
    for g in logs.describe_log_groups(logGroupNamePattern=NAME)["logGroups"] + logs.describe_log_groups(logGroupNamePattern=RUNTIME)["logGroups"]:
        if not g["logGroupName"].startswith(("/aws/codebuild/", "/aws/lambda/")):  # Terraform deletes those two
            logs.delete_log_group(logGroupName=g["logGroupName"]); say("deleted log group", g["logGroupName"])


if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in ("model", "prompt", "release", "status", "ask", "recall", "rollback", "flow", "judge", "browser", "drift", "fair", "cleanup"):
        raise SystemExit(__doc__)
    globals()[sys.argv[1]](*sys.argv[2:])
