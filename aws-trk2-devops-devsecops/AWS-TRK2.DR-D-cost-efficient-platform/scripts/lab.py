"""Runs the TRK2.DR-D lab from your computer.
  bill                 this month's real bill of this account, in the CFO's words, against the budget
  refuse               ask the golden path for a service without an owner, and one without a budget
  tokens               count what one question costs: the whole policy, or only the clauses that matter
  model [times]        the platform as built and as redesigned, at today's list prices. model 10: ten times the questions
  estimate             ask the AWS Pricing Calculator for the same numbers
  bench                the same small job on Lambda and Fargate: how fast, and what a million cost
  discount             what a Savings Plan would take off, and why it comes last
  team claims          call the model through a team's own profile
  hours                send the dev service to sleep, prove it, and wake it up
  quotas               how close the platform is to its limits
  alerts               the money alerts that arrived
  optimizer            what Compute Optimizer and Cost Optimization Hub know so far
  review               a Well-Architected review of the cost pillar: before and after
  cleanup              remove what the runs created. Then: terraform -chdir=terraform destroy"""
import base64, json, subprocess, sys, time
from concurrent.futures import ThreadPoolExecutor
from datetime import date, datetime, timedelta, timezone
from pathlib import Path
import boto3
from botocore.config import Config
from botocore.exceptions import ClientError

ROOT = Path(__file__).resolve().parents[1]
S = boto3.Session(region_name="us-east-1")
TRY = Config(retries={"max_attempts": 10, "mode": "adaptive"})
PARTS = json.loads((ROOT / "cost/parts.json").read_text())
MODEL = json.loads((ROOT / "cost/model.json").read_text())
CLAUDE = "anthropic.claude-haiku-4-5-20251001-v1:0"
_out = {}


def out(k):
    if not _out:
        _out.update({a: b["value"] for a, b in json.loads(subprocess.check_output(["terraform", f"-chdir={ROOT / 'terraform'}", "output", "-json"])).items()})
    return _out[k]


def say(*a):
    print(" ", *a, flush=True)


def bill():
    first, today = date.today().replace(day=1), date.today()
    r = S.client("ce").get_cost_and_usage(TimePeriod={"Start": str(first), "End": str(today)}, Granularity="MONTHLY", Metrics=["UnblendedCost"], GroupBy=[{"Type": "DIMENSION", "Key": "SERVICE"}])
    rows = sorted(((g["Keys"][0], float(g["Metrics"]["UnblendedCost"]["Amount"])) for g in r["ResultsByTime"][0]["Groups"]), key=lambda x: -x[1])
    total, limit = sum(c for _, c in rows), None
    b = S.client("budgets").describe_budget(AccountId=S.client("sts").get_caller_identity()["Account"], BudgetName=out("budget"))["Budget"]
    limit = float(b["BudgetLimit"]["Amount"])
    say(f"{first} to {today}, as AWS names it:")
    for n, c in rows[:8]:
        say(f"  {n[:46]:<46} ${c:6.2f}")
    say(f"  {'everything else':<46} ${total - sum(c for _, c in rows[:8]):6.2f}")
    say(f"total ${total:.2f}. The budget says ${limit:.2f}. That's {total / limit:.1f} times the budget")
    try:
        r = S.client("ce").get_cost_and_usage(TimePeriod={"Start": str(first), "End": str(today)}, Granularity="MONTHLY", Metrics=["UnblendedCost"], GroupBy=[{"Type": "COST_CATEGORY", "Key": out("name") + "-part"}])
        say("the same month in the CFO's words:")
        for g in sorted(r["ResultsByTime"][0]["Groups"], key=lambda g: -float(g["Metrics"]["UnblendedCost"]["Amount"])):
            say(f"  {(g['Keys'][0].split('$', 1)[1] or 'not sorted yet'):<46} ${float(g['Metrics']['UnblendedCost']['Amount']):6.2f}")
    except ClientError as e:
        say("cost category:", e.response["Error"]["Message"])
    f = b["CalculatedSpend"]
    say(f"what the budget itself sees: actual ${f['ActualSpend']['Amount']}, forecast ${f.get('ForecastedSpend', {}).get('Amount', 'not there yet')}")


def refuse():
    ok = {"team": "claims", "environment": "dev", "runtime": "lambda", "monthly_budget": 20}
    for name, bad in {"no owner": {"team": "nobody"}, "no budget": {"monthly_budget": 0}, "its own runtime": {"runtime": "ec2"}}.items():
        r = subprocess.run(["terraform", f"-chdir={ROOT / 'terraform'}", "plan", "-no-color", "-input=false", "-lock=false", "-var", "services=" + json.dumps({"rogue": {**ok, **bad}})], capture_output=True, text=True, encoding="utf-8")
        text = " ".join(l.strip(" │╵╷") for l in r.stderr.splitlines())
        msg = text.split("for_each")[0]
        for m in ("Every service needs an owner", "Every service needs a monthly_budget", "The golden path has two runtimes"):
            if m in text:
                msg = m + text.split(m, 1)[1].split(" This was checked")[0]
        say(f"{name:<16} {'REFUSED' if r.returncode else 'ALLOWED (!)'}  {msg.strip()}")


QUESTION = "Hail broke two of my windows and dented the roof on Tuesday. What do I pay myself, and what do you need from me?"


def count(text):
    return S.client("bedrock-runtime").count_tokens(modelId=CLAUDE, input={"converse": {"system": [{"text": "You answer questions about a home policy. Use only the policy below.\n" + text}], "messages": [{"role": "user", "content": [{"text": QUESTION}]}]}})["inputTokens"]


def policy():
    whole = (ROOT / "cost/policy.txt").read_text(encoding="utf-8")
    words = {w.strip(".,?").lower().rstrip("s") for w in QUESTION.split()} | {"glass"}
    return whole, "\n## ".join([""] + [c for c in whole.split("\n## ")[1:] if c.split(". ")[1].split("\n")[0].lower() in words])


def tokens(quiet=False):
    whole, chosen = policy()
    a, b = count(whole), count(chosen)
    if not quiet:
        q, p = MODEL["questions_per_month"], prices()
        say(f'question: "{QUESTION}"')
        for n, t in (("the whole policy, 20 chapters", a), ("only the chapters it needs, " + str(chosen.count("## ")), b)):
            say(f"  {n:<34} {t:>6,} tokens in · {q:,} questions a month = ${q * t / 1e6 * p['claude_in']:,.0f}")
        say(f"{a / b:.0f} times fewer. Counted by Amazon Bedrock (CountTokens), which is free and doesn't run the model")
    return a, b


PRICE = {  # what to look for in the AWS Price List
    "claude_in": ("AmazonBedrockFoundationModels", "USE1-MP:USE1_InputTokenCount-Units"), "claude_out": ("AmazonBedrockFoundationModels", "USE1-MP:USE1_OutputTokenCount-Units"),
    "nova_in": ("AmazonBedrock", "USE1-NovaLite-input-tokens"), "nova_out": ("AmazonBedrock", "USE1-NovaLite-output-tokens"),
    "endpoint": ("AmazonSageMaker", "USE1-Host:ml.c5.xlarge"), "eks": ("AmazonEKS", "USE1-AmazonEKS-Hours:perCluster"), "node": ("AmazonEC2", "BoxUsage:t3.medium"),
    "fargate_cpu": ("AmazonECS", "USE1-Fargate-vCPU-Hours:perCPU"), "fargate_gb": ("AmazonECS", "USE1-Fargate-GB-Hours"),
    "fargate_arm_cpu": ("AmazonECS", "USE1-Fargate-ARM-vCPU-Hours:perCPU"), "fargate_arm_gb": ("AmazonECS", "USE1-Fargate-ARM-GB-Hours"),
    "lambda": ("AWSLambda", "Lambda-GB-Second"), "lambda_arm": ("AWSLambda", "Lambda-GB-Second-ARM"), "lambda_req": ("AWSLambda", "Request"),
    "nat": ("AmazonEC2", "NatGateway-Hours"), "nat_gb": ("AmazonEC2", "NatGateway-Bytes"), "alb": ("AWSELB", "LoadBalancerUsage"), "logs": ("AmazonCloudWatch", "USE1-DataProcessing-Bytes")}


def price(key):
    svc, usage = PRICE[key]
    f = {"usagetype": usage, "regionCode": "us-east-1"}
    if key == "node":
        f |= {"operatingSystem": "Linux", "tenancy": "Shared", "preInstalledSw": "NA", "capacitystatus": "Used", "licenseModel": "No License required"}
    if key == "alb":
        f["operation"] = "LoadBalancing:Application"
    if key.startswith("claude"):
        f["servicename"] = "Claude Haiku 4.5 (Amazon Bedrock Edition)"
    found = []
    for x in S.client("pricing", config=TRY).get_products(ServiceCode=svc, Filters=[{"Type": "TERM_MATCH", "Field": k, "Value": v} for k, v in f.items()])["PriceList"]:
        for t in json.loads(x)["terms"].get("OnDemand", {}).values():
            found += [(float(d["beginRange"]), float(d["pricePerUnit"]["USD"])) for d in t["priceDimensions"].values()]
    return min(x for x in found if x[1] > 0)[1]  # the first tier


_prices = {}


def prices():
    if not _prices:
        with ThreadPoolExecutor(3) as ex:
            _prices.update(zip(PRICE, ex.map(price, PRICE)))
    return _prices


def rows():
    whole, chosen = tokens(quiet=True)
    v = {"q": MODEL["questions_per_month"], "whole": whole, "chosen": chosen, "month": MODEL["hours_month"], "office": MODEL["hours_office"]}
    p = prices()
    for l in MODEL["lines"]:
        b, a = (eval(l[k], {"__builtins__": {}}, v) for k in ("before", "after"))
        yield {**l, "b": b * p[l["price"]], "a": a * p[l["price"]], "qb": b, "qa": a}


def model(times="1"):
    MODEL["questions_per_month"] *= float(times); r = list(rows())
    if times != "1": say(f"the same platform with {times} times the questions: {MODEL['questions_per_month']:,.0f} a month")
    say(f"{'one month':<34}{'as built':>10}{'redesigned':>12}")
    for part in dict.fromkeys(x["part"] for x in r):
        say(f"{part.upper():<34}{sum(x['b'] for x in r if x['part'] == part):>10,.0f}{sum(x['a'] for x in r if x['part'] == part):>12,.0f}")
        for x in r:
            if x["part"] == part:
                say(f"  {x['item']:<32}{x['b']:>10,.0f}{x['a']:>12,.0f}   {x['why']}")
    b, a, limit = sum(x["b"] for x in r), sum(x["a"] for x in r), MODEL["budget"]
    say(f"{'TOTAL, dollars a month':<34}{b:>10,.0f}{a:>12,.0f}")
    say(f"budget ${limit:,}: as built {b / limit:.1f} times over it, redesigned {a / limit:.0%} of it")
    (ROOT / "cost/prices.json").write_text(json.dumps({"date": str(date.today()), "region": "us-east-1", "usd": prices()}, indent=1))


def estimate():
    c, acct = S.client("bcm-pricing-calculator"), S.client("sts").get_caller_identity()["Account"]
    r = [x for x in rows() if not x["price"].startswith(("claude", "nova"))]
    for side, q in (("as-built", "qb"), ("redesigned", "qa")):
        e = c.create_workload_estimate(name=f"{out('name')}-{side}", rateType="BEFORE_DISCOUNTS")["id"]
        use = [{"serviceCode": PRICE[x["price"]][0], "usageType": PRICE[x["price"]][1], "operation": OPS.get(x["price"], ""), "key": str(i), "group": x["part"].replace(" ", "-"), "usageAccountId": acct, "amount": x[q]} for i, x in enumerate(r) if x[q]]
        got = c.batch_create_workload_estimate_usage(workloadEstimateId=e, usage=use)
        for x in got["errors"]:
            say("  not priced:", x.get("errorMessage", x), r[int(x["key"])]["item"])
        for _ in range(20):
            d = c.get_workload_estimate(identifier=e)
            if d["status"] != "UPDATING":
                break
            time.sleep(3)
        ours = sum(x[q.replace("q", "")] for i, x in enumerate(r) if x[q] and str(i) not in {y["key"] for y in got["errors"]})
        say(f"{side:<11} AWS Pricing Calculator ${d.get('totalCost', 0):>8,.2f} · our model ${ours:>8,.2f} · without the model tokens · {d['status']}")


OPS = {"endpoint": "RunInstance", "eks": "CreateOperation", "node": "RunInstances", "nat": "NatGateway", "nat_gb": "NatGateway", "alb": "LoadBalancing:Application", "logs": "PutLogEvents"}


def bench():
    lam, p = S.client("lambda"), prices()
    f = out("services")["letters"]["name"]
    keep = lam.get_function_configuration(FunctionName=f)
    code = (ROOT / f"terraform/.build/{f}.zip").read_bytes()
    say(f"{'the same job':<26}{'ms each':>9}{'1 million jobs':>16}")
    def ready():
        lam.get_waiter("function_updated_v2").wait(FunctionName=f)
    try:
        for arch in ("x86_64", "arm64"):
            lam.update_function_code(FunctionName=f, ZipFile=code, Architectures=[arch]); ready()
            for mb in (128, 512, 1769):
                lam.update_function_configuration(FunctionName=f, MemorySize=mb); ready()
                ms = []
                for i in range(9):
                    log = lam.invoke(FunctionName=f, LogType="Tail")
                    line = base64.b64decode(log["LogResult"]).decode()
                    ms.append(float(line.split("\tBilled Duration: ")[1].split(" ")[0]))
                ms = sorted(ms[1:])[4]  # without the first start; the middle one
                cost = 1e6 * (ms / 1000 * mb / 1024 * p["lambda_arm" if arch == "arm64" else "lambda"] + p["lambda_req"])
                say(f"{'Lambda ' + arch + ' ' + str(mb) + ' MB':<26}{ms:>9.0f}{'$%.2f' % cost:>16}")
    finally:
        lam.update_function_code(FunctionName=f, ZipFile=code, Architectures=keep["Architectures"]); ready()
        lam.update_function_configuration(FunctionName=f, MemorySize=keep["MemorySize"]); ready()
    e = [json.loads(x["message"]) for pg in S.client("logs").get_paginator("filter_log_events").paginate(logGroupName=out("services")["scanner"]["log"], filterPattern='"bench"') for x in pg["events"]]
    if e:
        ms, hour = e[-1]["ms_each"], 0.25 * p["fargate_arm_cpu"] + 0.5 * p["fargate_arm_gb"]
        say(f"{'Fargate arm64 0.25 vCPU':<26}{ms:>9.0f}{'$%.2f' % (1e6 * ms / 3.6e6 * hour):>16}   only if it's busy all the time")
        month, per = hour * 730, 1e6 * ms / 3.6e6 * hour
        say(f"that task costs ${month:.2f} a month, busy or not. It can do {730 * 3.6e6 / ms / 1e6:,.0f} million jobs in that time")


def discount():
    c = S.client("savingsplans")
    for name, prod, usage in (("Fargate Arm vCPU", "Fargate", "USE1-Fargate-ARM-vCPU-Hours:perCPU"), ("Lambda Arm", "Lambda", "Lambda-GB-Second-ARM"), ("t3.medium", "EC2", "BoxUsage:t3.medium"), ("ml.c5.xlarge endpoint", "SageMaker", "USE1-Host:ml.c5.xlarge")):
        r = c.describe_savings_plans_offering_rates(savingsPlanPaymentOptions=["No Upfront"], savingsPlanTypes=["SageMaker" if prod == "SageMaker" else "Compute"], products=[prod], usageTypes=[usage])["searchResults"]
        r = [x for x in r if x["savingsPlanOffering"]["durationSeconds"] == 31536000 and all(q["value"] in ("us-east-1", "Linux/UNIX", "shared", "t3", "t3.medium", "ml.c5", "ml.c5.xlarge") or q["name"] not in ("tenancy", "productDescription") for q in x["properties"])]
        k = {"Fargate Arm vCPU": "fargate_arm_cpu", "Lambda Arm": "lambda_arm", "t3.medium": "node", "ml.c5.xlarge endpoint": "endpoint"}[name]
        rate = max((float(x["rate"]) for x in r), default=0)
        say(f"  {name:<24} on demand ${prices()[k]:.7g} · one year, nothing upfront ${rate:.7g} · {1 - rate / prices()[k]:.0%} less" if rate else f"  {name:<24} no rate found")
    r = S.client("ce").get_savings_plans_purchase_recommendation(SavingsPlansType="COMPUTE_SP", TermInYears="ONE_YEAR", PaymentOption="NO_UPFRONT", LookbackPeriodInDays="THIRTY_DAYS")["SavingsPlansPurchaseRecommendation"]
    d = r.get("SavingsPlansPurchaseRecommendationDetails")
    say("what AWS recommends for this account:", json.dumps(d[0])[:200] if d else "nothing. There isn't enough steady use to commit to")


def team(name="claims"):
    arn = out("profiles")[name]
    b = S.client("bedrock")
    say(f"profile {arn.split('/')[-1]} · tags {[t['key'] + '=' + t['value'] for t in b.list_tags_for_resource(resourceARN=arn)['tags'] if t['key'] == 'Team']}")
    try:
        r = S.client("bedrock-runtime").converse(modelId=arn, messages=[{"role": "user", "content": [{"text": "Say hello"}]}], inferenceConfig={"maxTokens": 10})
        say("answered:", r["output"]["message"]["content"][0]["text"], r["usage"])
    except ClientError as e:
        say(e.response["Error"]["Code"], "·", e.response["Error"]["Message"])


def hours():
    a, e, s, c = S.client("application-autoscaling"), S.client("ecs"), out("services")["scanner"]["name"], out("cluster")
    rid = f"service/{c}/{s}"
    for x in a.describe_scheduled_actions(ServiceNamespace="ecs", ResourceId=rid)["ScheduledActions"]:
        say(f"every weekday: {x['ScheduledActionName']:<8} {x['Schedule']} {x.get('Timezone')} → {x['ScalableTargetAction']['MaxCapacity']} task(s)")
    state = lambda: e.describe_services(cluster=c, services=[s])["services"][0]
    say(f"now: {state()['runningCount']} running, on {state()['capacityProviderStrategy'][0]['capacityProvider']}. Setting a one-time evening for the next minute")
    for n, want in (("test-evening", 0), ("test-morning", 1)):
        at = datetime.now(timezone.utc) + timedelta(seconds=75)
        a.put_scheduled_action(ServiceNamespace="ecs", ScheduledActionName=n, ResourceId=rid, ScalableDimension="ecs:service:DesiredCount", Schedule=at.strftime("at(%Y-%m-%dT%H:%M:%S)"), ScalableTargetAction={"MinCapacity": want, "MaxCapacity": want})
        t = time.time()
        while state()["runningCount"] != want and time.time() - t < 420:
            time.sleep(5)
        say(f"{n}: {state()['runningCount']} running after {time.time() - t:.0f} s")
        try:
            a.delete_scheduled_action(ServiceNamespace="ecs", ScheduledActionName=n, ResourceId=rid, ScalableDimension="ecs:service:DesiredCount")
        except a.exceptions.ObjectNotFoundException:
            pass
    say("asleep from 19:00 to 07:00 and all weekend: 60 of 168 hours left, 64% less")


def quotas():
    q, cw = S.client("service-quotas"), S.client("cloudwatch")
    for name, svc, code in (("Fargate vCPU", "fargate", "L-3032A538"), ("Fargate Spot vCPU", "fargate", "L-36FBB829"), ("Lambda, running at once", "lambda", "L-B99A9384"), ("EC2 Standard vCPU", "ec2", "L-1216C47A"), ("NAT gateways per zone", "vpc", "L-FE5A380F"), ("VPCs per Region", "vpc", "L-F678F1CE")):
        x = q.get_service_quota(ServiceCode=svc, QuotaCode=code)["Quota"]
        used = ""
        if x.get("UsageMetric", {}).get("MetricName"):
            m = x["UsageMetric"]
            d = cw.get_metric_statistics(Namespace=m["MetricNamespace"], MetricName=m["MetricName"], Dimensions=[{"Name": k, "Value": v} for k, v in m["MetricDimensions"].items()], StartTime=datetime.now(timezone.utc) - timedelta(hours=3), EndTime=datetime.now(timezone.utc), Period=300, Statistics=["Maximum"])["Datapoints"]
            used = f"most used in 3 hours: {max((y['Maximum'] for y in d), default=0):g}"
        say(f"  {name:<26} limit {x['Value']:>7,.0f}   {used}")
    n = [x for pg in q.get_paginator("list_service_quotas").paginate(ServiceCode="bedrock") for x in pg["Quotas"] if "tokens per day" in x["QuotaName"].lower() and "Haiku 4.5" in x["QuotaName"]]
    for x in n[:2]:
        say(f"  {x['QuotaName'][:70]}: {x['Value']:,.0f}")
    al = cw.describe_alarms(AlarmNames=[out("name") + "-fargate-quota"])["MetricAlarms"][0]
    say(f"alarm at 80% of the Fargate quota: {al['StateValue']}")


def alerts():
    s, n = S.client("sqs"), 0
    while m := s.receive_message(QueueUrl=out("queue"), MaxNumberOfMessages=10, WaitTimeSeconds=3, VisibilityTimeout=5, AttributeNames=["SentTimestamp"]).get("Messages"):
        seen = len(m)
        for x in m:
            say(datetime.fromtimestamp(int(x["Attributes"]["SentTimestamp"]) / 1000).strftime("%H:%M:%S"), "·", " | ".join(l.strip() for l in x["Body"].splitlines() if l.strip())[:900])
        n += seen
        break
    say(f"{n} money alert(s) in the queue")


def optimizer():
    co = S.client("compute-optimizer")
    say("Compute Optimizer:", co.get_enrollment_status()["status"])
    for n, f, k in (("Lambda functions", co.get_lambda_function_recommendations, "lambdaFunctionRecommendations"), ("ECS services on Fargate", co.get_ecs_service_recommendations, "ecsServiceRecommendations"), ("EC2 instances", co.get_ec2_instance_recommendations, "instanceRecommendations")):
        try:
            r = f()[k]
            say(f"  {n:<26} {len(r)} with a finding", *[x.get("finding") for x in r[:3]])
        except ClientError as e:
            say(f"  {n:<26} {e.response['Error']['Code']}")
    try:
        r = S.client("cost-optimization-hub").list_recommendations()["items"]
        say(f"Cost Optimization Hub: {len(r)} recommendation(s)", *[(x["currentResourceType"], x["actionType"], round(x["estimatedMonthlySavings"], 2)) for x in r[:5]])
    except ClientError as e:
        say("Cost Optimization Hub:", e.response["Error"]["Message"])


def review():
    w = S.client("wellarchitected")
    wid = w.create_workload(WorkloadName=out("name"), Description="Halcyon delivery platform (made up)", Environment="PREPRODUCTION", AwsRegions=["us-east-1"], ReviewOwner="platform team", Lenses=["wellarchitected"], ClientRequestToken=str(time.time()))["WorkloadId"]
    qs = [q for pg in range(1) for q in w.list_answers(WorkloadId=wid, LensAlias="wellarchitected", PillarId="costOptimization", MaxResults=50)["AnswerSummaries"]]
    risk = lambda: w.get_lens_review(WorkloadId=wid, LensAlias="wellarchitected")["LensReview"]["PillarReviewSummaries"]
    def answer(which):
        for q in qs:
            pick = [c["ChoiceId"] for c in q["Choices"] if not c["ChoiceId"].endswith("_no") and any(k in c["Title"].lower() for k in which)]
            none = [c["ChoiceId"] for c in q["Choices"] if c["ChoiceId"].endswith("_no")]
            w.update_answer(WorkloadId=wid, LensAlias="wellarchitected", QuestionId=q["QuestionId"], SelectedChoices=pick or none, IsApplicable=True)
            time.sleep(0.25)
        c = next(p for p in risk() if p["PillarId"] == "costOptimization")["RiskCounts"]
        return f"high risk {c.get('HIGH', 0)}, medium risk {c.get('MEDIUM', 0)}, no risk {c.get('NONE', 0)}"
    say(f"the cost pillar has {len(qs)} questions")
    say("as built (nothing in place):  ", answer([]))
    done = ["tag", "budget", "category", "categories", "attribution", "anomal", "organization information", "quotas", "goals and targets", "account structure", "groups and roles", "cost controls", "decommission", "schedul", "dynamic", "throttle", "metrics", "pricing model", "regions based on cost", "data transfer", "services to reduce", "over time", "all components", "thorough analysis", "cost modeling", "size based on", "size automatically", "type, size", "workload demand", "review process", "report", "monitor cost", "culture", "ownership", "partnership", "awareness", "keep up", "quantify", "detailed", "billing and cost", "cost metrics", "lifecycle", "track", "analysis at the management", "third-party", "software", "automat"]
    say("redesigned:                   ", answer(done))
    say("the answers are ours: the tool counts risks, it doesn't check whether they're true")


def cleanup():
    c, w, n = S.client("bcm-pricing-calculator"), S.client("wellarchitected"), out("name")
    for e in c.list_workload_estimates()["items"]:
        if e["name"].startswith(n):
            c.delete_workload_estimate(identifier=e["id"]); say("deleted estimate", e["name"])
    for x in w.list_workloads(WorkloadNamePrefix=n)["WorkloadSummaries"]:
        w.delete_workload(WorkloadId=x["WorkloadId"], ClientRequestToken=str(time.time())); say("deleted review", x["WorkloadName"])
    say("now: terraform -chdir=terraform destroy")


if __name__ == "__main__":
    cmds = {f.__name__: f for f in (bill, refuse, tokens, model, estimate, bench, discount, team, hours, quotas, alerts, optimizer, review, cleanup)}
    if len(sys.argv) < 2 or sys.argv[1] not in cmds:
        sys.exit(__doc__)
    cmds[sys.argv[1]](*sys.argv[2:])
