"""AWS-TRK2.07 lab driver.

  python scripts/lab.py <command>

Commands
  setup             switch on Application Signals (once per account)
  ask [n]           ask the assistant n times and show where the time went, as the app reports it
  fault on|off      3 more seconds in every search, or back to normal
  where [minutes]   the same question put to X-Ray: how long each step took, across every trace
  trace             the slowest trace, drawn as a tree
  logs [minutes]    Logs Insights: retrieval against model, and what retrieval was waiting for
  model             Managed Prometheus: what the model server says about itself
  canary            the last runs of the canary, and the alarm behind it
  users [minutes]   RUM: what real browsers felt
  sampling <percent> [gateway|app]   change how many requests are recorded, and who decides
  objective         a service level objective: 95% of answers within the promise
  investigate       let AWS Ops Agent look for the cause, and print what it found
  cost              what tracing would cost at one million answers a month
  cleanup           delete what Terraform doesn't know about
"""
import datetime as dt, json, pathlib, re, statistics as st, subprocess, sys, time, urllib.parse, urllib.request
from concurrent.futures import ThreadPoolExecutor
import boto3
from botocore.auth import SigV4Auth
from botocore.awsrequest import AWSRequest
from botocore.exceptions import ClientError

LAB = pathlib.Path(__file__).resolve().parents[1]
OUT = {k: v["value"] for k, v in json.loads(subprocess.run(["terraform", f"-chdir={LAB}/terraform", "output", "-json"],
       capture_output=True, text=True, check=True).stdout).items()}
REGION, NAME, SERVICE, PROMISE = "us-east-1", OUT["name"], OUT["service"], OUT["promise_seconds"]
S = boto3.Session(region_name=REGION)
xray, ssm, logs, cw, syn = (S.client(n) for n in ("xray", "ssm", "logs", "cloudwatch", "synthetics"))
QUESTIONS = [("HM-1001", "Is hail damage to the car covered, and what is the deductible?"), ("HM-1002", "Is storm damage to the roof covered, and what is the deductible?"),
             ("HM-1001", "Does the customer get a rental car, and for how many days?"), ("HM-1001", "Is a cracked windscreen repaired without a deductible?")]
say = lambda *a: print(" ", *a, flush=True)
now = lambda: dt.datetime.now(dt.timezone.utc)


def post(q):
    t0 = time.time()
    r = json.loads(urllib.request.urlopen(urllib.request.Request(OUT["url"] + "/ask", json.dumps({"policy": q[0], "question": q[1]}).encode(), {"Content-Type": "application/json"}), timeout=29).read())
    return {**r, "outside_ms": round((time.time() - t0) * 1000)}


def setup():
    S.client("application-signals").start_discovery()
    say("Application Signals is on: CloudWatch finds services by their traces")


def ask(n="4"):
    n = int(n)
    rows = []
    for i in range(n):
        q = QUESTIONS[i % 4]; r = post(q); rows.append(r)
        say(f"{r['outside_ms'] / 1000:4.1f} s  retrieval {r['retrieval_ms']:5} ms · tool {r['tool_ms']:4} ms · model {r['model_ms']:5} ms   {r['answer'][:100]}")
    m = {k: st.mean(r[k] for r in rows) / 1000 for k in ("outside_ms", "retrieval_ms", "tool_ms", "model_ms")}
    say(f"average {m['outside_ms']:.1f} s = retrieval {m['retrieval_ms']:.1f} + tool {m['tool_ms']:.1f} + model {m['model_ms']:.1f} + everything else {m['outside_ms'] - m['retrieval_ms'] - m['tool_ms'] - m['model_ms']:.1f}")
    say(f"the promise is {PROMISE} s: {'kept' if m['outside_ms'] <= PROMISE else 'BROKEN'}")


def fault(on="on"):
    ssm.put_parameter(Name=OUT["fault"], Value="3" if on == "on" else "0", Type="String", Overwrite=True)
    say("every search now waits 3 seconds more" if on == "on" else "searches are back to normal")


# ---------------------------------------------------------------- X-Ray
def traces(minutes, only=f'service("{OUT["name"]}-assistant")'):
    end = now()
    ids = [t["Id"] for p in xray.get_paginator("get_trace_summaries").paginate(StartTime=end - dt.timedelta(minutes=float(minutes)), EndTime=end, FilterExpression=only) for t in p["TraceSummaries"]]
    got = []
    for i in range(0, len(ids), 5):
        for t in xray.batch_get_traces(TraceIds=ids[i:i + 5])["Traces"]:
            got.append([json.loads(s["Document"]) for s in t["Segments"]])
    return got


def walk(x, depth=0):
    yield x, depth
    for s in sorted(x.get("subsegments", []), key=lambda s: s["start_time"]):
        yield from walk(s, depth + 1)


def ms(x):
    return (x.get("end_time", x["start_time"]) - x["start_time"]) * 1000


def where(minutes="10"):
    took = {}
    ts = [t for t in traces(minutes) if any(s["name"] == SERVICE for s in t)]
    for t in ts:
        for seg in t:
            for x, _ in walk(seg):
                if seg["name"] == SERVICE and x["name"] in ("retrieval", "tool", "model"):
                    took.setdefault(x["name"], []).append(ms(x))
            if seg["name"].endswith("-api/live"):
                took.setdefault("whole request", []).append(ms(seg))
    if not ts:
        raise SystemExit("  no traces yet: ask something and wait 30 seconds")
    total = st.mean(took["whole request"])
    say(f"{len(ts)} traces in the last {minutes} minutes")
    for k, v in sorted(took.items(), key=lambda kv: -st.mean(kv[1])):
        say(f"{k:14} average {st.mean(v) / 1000:5.2f} s   slowest {max(v) / 1000:5.2f} s   {'#' * round(40 * st.mean(v) / total)} {st.mean(v) / total:.0%}")


def trace():
    ts = [t for t in traces("20") if any(s["name"].endswith("-api/live") for s in t)]
    t = max(ts, key=lambda t: ms(next(s for s in t if s["name"].endswith("-api/live"))))
    by_parent = {}
    ids = {x["id"] for s in t for x, _ in walk(s)}
    for s in t:
        by_parent.setdefault(s.get("parent_id") if s.get("parent_id") in ids else None, []).append(s)

    def show(x, d):
        say(f"{'  ' * d}{x['name'][:44 - 2 * d]:{46 - 2 * d}}{ms(x):7.0f} ms")
        for c in sorted(x.get("subsegments", []) + by_parent.get(x["id"], []), key=lambda c: c["start_time"]):
            if ms(c) >= 5 or c.get("subsegments") or c["id"] in by_parent:
                show(c, d + 1)
    for root in by_parent[None]:
        show(root, 0)
    say("trace", t[0]["trace_id"])


# ---------------------------------------------------------------- logs, metrics, canary, browsers
def insights(groups, query, minutes):
    q = logs.start_query(logGroupNames=groups, startTime=int(time.time() - 60 * float(minutes)), endTime=int(time.time()), queryString=query)["queryId"]
    while (r := logs.get_query_results(queryId=q))["status"] in ("Running", "Scheduled"):
        time.sleep(1)
    return [{f["field"]: f["value"] for f in row} for row in r["results"]]


def table(rows):
    if not rows:
        say("nothing yet"); return
    w = {k: max(len(k), *(len(r.get(k, "")[:22]) for r in rows)) for k in rows[0]}
    say("  ".join(f"{k:{w[k]}}" for k in w))
    for r in rows:
        say("  ".join(f"{r.get(k, '')[:22]:{w[k]}}" for k in w))


def logs_(minutes="15"):
    say("the assistant, minute by minute")
    table(insights([OUT["log_group"]], 'filter event = "answer" | stats count(*) as answers, avg(retrieval_ms) as retrieval, avg(tool_ms) as tool, avg(model_ms) as model, pct(total_ms, 90) as p90 by bin(1m) as minute | sort minute', minutes))
    say("inside retrieval: waiting for the index, or searching?")
    table(insights([f"/aws/lambda/{NAME}-retrieval"], 'filter event = "retrieval" | stats count(*) as searches, avg(index_wait_ms) as waiting, avg(search_ms) as searching by bin(1m) as minute | sort minute', minutes))


def prom(q):
    url = OUT["prometheus"] + "api/v1/query?" + urllib.parse.urlencode({"query": q}, quote_via=urllib.parse.quote)
    r = AWSRequest("GET", url); SigV4Auth(S.get_credentials(), "aps", REGION).add_auth(r)
    d = json.loads(urllib.request.urlopen(urllib.request.Request(url, headers=dict(r.headers)), timeout=20).read())["data"]["result"]
    return float(d[0]["value"][1]) if d else None


def model():
    for what, q in (("words read per second (tokens)", "avg_over_time(llamacpp:prompt_tokens_seconds[15m])"), ("words written per second (tokens)", "avg_over_time(llamacpp:predicted_tokens_seconds[15m])"),
                    ("tokens written in 15 minutes", "increase(llamacpp:tokens_predicted_total[15m])"), ("requests waiting right now", "llamacpp:requests_deferred")):
        v = prom(q)
        say(f"{what:36} {'no data yet' if v is None else f'{v:.1f}'}")


def canary():
    for r in reversed(syn.get_canary_runs(Name=OUT["canary"], MaxResults=10)["CanaryRuns"]):
        say(f"{r['Timeline']['Started']:%H:%M:%S}  {r['Status']['State']:7} {r['Status'].get('StateReason', '')[:110]}")
    a = cw.describe_alarms(AlarmNames=[OUT["alarm"]])["MetricAlarms"][0]
    say(f"alarm {a['AlarmName']}: {a['StateValue']} since {a['StateUpdatedTimestamp']:%H:%M:%S}")


def users(minutes="30"):
    r = S.client("rum").get_app_monitor_data(Name=OUT["rum_monitor"], TimeRange={"After": int((time.time() - 60 * float(minutes)) * 1000), "Before": int(time.time() * 1000)}, MaxResults=100)["Events"]
    ev = [json.loads(e) for e in r]
    say(f"{len(ev)} events from {len({e['user_details']['sessionId'] for e in ev})} session(s)")
    for e in ev:
        d = e["event_details"]
        d = json.loads(d) if isinstance(d, str) else d
        if e["event_type"].endswith("http_event"):
            say(f"{d['request']['method']} {d['request']['url'].split('/live')[-1]:8} {d.get('duration', 0) / 1000:.1f} s in {e['metadata']['browserName']} on {e['metadata']['osName']}  trace {d.get('trace_id', '-')}")


def sampling(pct, who="gateway"):
    """who decides which requests are recorded: the gateway (its tracing is on), or the app (the gateway's tracing is off)."""
    gw, api = S.client("apigateway"), OUT["url"].split("//")[1].split(".")[0]
    gw.update_stage(restApiId=api, stageName="live", patchOperations=[{"op": "replace", "path": "/tracingEnabled", "value": str(who == "gateway").lower()}])
    r = next(x["SamplingRule"] for x in xray.get_sampling_rules()["SamplingRuleRecords"] if x["SamplingRule"]["RuleName"] == NAME)
    xray.update_sampling_rule(SamplingRuleUpdate={"RuleARN": r["RuleARN"], "FixedRate": float(pct) / 100})
    say(f"rule {NAME}: record {pct}% of requests. The {who} decides. Waiting 60 s for everyone to read the rule"); time.sleep(60)
    t0 = time.time()
    with ThreadPoolExecutor(2) as ex:
        r = list(ex.map(lambda i: post(QUESTIONS[i % 4]), range(20)))
    slow = sum(x["outside_ms"] > PROMISE * 1000 for x in r)
    time.sleep(25)
    kept = traces((time.time() - t0) / 60 + 0.05, f'service("{NAME}-assistant") AND http.method = "POST"')
    say(f"sent 20 questions, {slow} of them too slow. X-Ray kept {len(kept)} traces")


def objective():
    a = S.client("application-signals")
    try:
        a.create_service_level_objective(Name=f"{NAME}-answers-in-time", Description=f"95% of answers within {PROMISE} seconds",
            RequestBasedSliConfig={"RequestBasedSliMetricConfig": {"KeyAttributes": {"Type": "Service", "Name": SERVICE, "Environment": "production"}, "OperationName": "POST /ask", "MetricType": "LATENCY"},
                                   "ComparisonOperator": "LessThanOrEqualTo", "MetricThreshold": float(PROMISE * 1000)},
            Goal={"Interval": {"RollingInterval": {"DurationUnit": "DAY", "Duration": 1}}, "AttainmentGoal": 95.0, "WarningThreshold": 50.0})
        say("objective created")
    except ClientError as e:
        if "Conflict" not in e.response["Error"]["Code"]:
            raise
    r = a.batch_get_service_level_objective_budget_report(Timestamp=now(), SloIds=[f"{NAME}-answers-in-time"])
    for x in r["Reports"]:
        say(f"95% of answers within {PROMISE} s: {x['BudgetStatus']}, {x.get('Attainment', 0):.1f}% kept")
    for x in r["Errors"]:
        say(x["ErrorMessage"])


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


def investigate():
    ops, sp, acct = S.client("devops-agent"), OUT["agent_space"], S.client("sts").get_caller_identity()["Account"]
    if not sp:
        sys.exit("  switch it on first: enable_ops_agent = true, then apply")
    if not ops.list_associations(agentSpaceId=sp)["associations"]:
        ops.associate_service(agentSpaceId=sp, serviceId="aws", configuration={"aws": {"assumableRoleArn": OUT["investigator_role"], "accountId": acct, "accountType": "monitor"}})
        say("the agent may read this account, through a role that can't change anything")
    web_app(ops, sp)
    a, t0 = cw.describe_alarms(AlarmNames=[OUT["alarm"]])["MetricAlarms"][0], time.time()
    t = ops.create_backlog_task(agentSpaceId=sp, taskType="INVESTIGATION", priority="HIGH", title="The claims assistant is slow",
        description=f"CloudWatch alarm {a['AlarmName']} in {REGION} is {a['StateValue']} since {a['StateUpdatedTimestamp'].isoformat()}. Answers from the service {SERVICE} take longer than the promised {PROMISE} seconds. "
                    "Is it the network, the retrieval, the tool or the model? Find the root cause.")["task"]
    say(f"{dt.datetime.now():%H:%M:%S}  investigation started")
    while t["status"] not in ("COMPLETED", "FAILED", "TIMED_OUT", "CANCELED") and time.time() - t0 < 1500:
        time.sleep(10); t = ops.get_backlog_task(agentSpaceId=sp, taskId=t["taskId"])["task"]
    say(f"{dt.datetime.now():%H:%M:%S}  {t['status']} after {int(time.time() - t0)} s", t.get("statusReason", ""))
    for x in ops.list_executions(agentSpaceId=sp, taskId=t["taskId"]).get("executions", []):
        more = {}
        while True:
            r = ops.list_journal_records(agentSpaceId=sp, executionId=x["executionId"], order="ASC", limit=100, **more)
            for rec in r["records"]:
                text = rec["content"] if isinstance(rec["content"], str) else json.dumps(rec["content"])
                say(f"[{rec['recordType']}] {mask(text)[:1500]}")
            if not r.get("nextToken"):
                break
            more = {"nextToken": r["nextToken"]}


def cost():
    n = 1_000_000
    say("1,000,000 answers a month, 5.00 dollars per million traces recorded (check the X-Ray price page before quoting)")
    for p in (100, 10, 5, 1):
        say(f"record {p:3}%  {n * p // 100:9,} traces  {max(0, n * p / 100 - 100_000) / 1e6 * 5:6.2f} dollars a month after the free 100,000")


def cleanup():
    a = S.client("application-signals")
    try:
        a.delete_service_level_objective(Id=f"{NAME}-answers-in-time"); say("deleted the objective")
    except ClientError:
        pass
    if OUT["agent_space"]:
        o = S.client("devops-agent")
        for x in o.list_associations(agentSpaceId=OUT["agent_space"])["associations"]:
            o.disassociate_service(agentSpaceId=OUT["agent_space"], associationId=x["associationId"]); say("agent disconnected")
    for p in ("/aws/application-signals/", f"/aws/lambda/cwsyn-{NAME}", f"/aws/vendedlogs/RUMService_{NAME}"):
        for g in logs.describe_log_groups(logGroupNamePrefix=p)["logGroups"]:
            logs.delete_log_group(logGroupName=g["logGroupName"]); say("deleted log group", g["logGroupName"])


if __name__ == "__main__":
    fns = {f.__name__.strip("_"): f for f in (setup, ask, fault, where, trace, logs_, model, canary, users, sampling, objective, investigate, cost, cleanup)}
    if len(sys.argv) < 2 or sys.argv[1] not in fns:
        sys.exit(__doc__)
    fns[sys.argv[1]](*sys.argv[2:])
