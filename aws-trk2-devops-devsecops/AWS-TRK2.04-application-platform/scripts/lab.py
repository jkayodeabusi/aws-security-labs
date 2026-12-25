"""AWS-TRK2.04 lab driver.

  python scripts/lab.py <command>

Commands
  images                 build both images in CodeBuild and push them to ECR (about 4 minutes)
  status                 what runs on each platform
  registry               fill the pull-through cache, and preview what the lifecycle rule would remove
  claims                 team 1 and 2: ask the claims API, which asks `rates` by name
  receipts               team 3: drop a receipt in S3 and read the function's result
  model                  team 4: namespace, model copy and model server on EKS (about 4 minutes)
  ask                    the same question to the model on EKS and to Bedrock through the claims API
  identity               three pods, one bucket: who can read the model?
  express up|down        team 5: the partner portal in one command, then delete it
  stress                 a privileged pod, an unlabelled caller and a replaced image tag, all refused
  cleanup                delete what Terraform doesn't know about
"""
import base64, hashlib, json, os, re, ssl, subprocess, sys, time, urllib.error, urllib.request
from concurrent.futures import ThreadPoolExecutor
import boto3
from botocore.exceptions import ClientError

HERE = os.path.dirname(os.path.abspath(__file__))
LAB = os.path.dirname(HERE)
OUT = {k: v["value"] for k, v in json.loads(subprocess.run(["terraform", f"-chdir={LAB}/terraform", "output", "-json"],
       capture_output=True, text=True, check=True).stdout).items()}
REGION = "us-east-1"
S = boto3.Session(region_name=REGION)
ecs, ecr, s3, lam, cb = (S.client(n) for n in ("ecs", "ecr", "s3", "lambda", "codebuild"))
NAME, REG, BUCKET, NS = OUT["name"], OUT["registry"], OUT["data_bucket"], "claims-ai"


def get(url, timeout=20):
    try:
        with urllib.request.urlopen(url, timeout=timeout) as r:
            return r.status, r.read().decode()
    except urllib.error.HTTPError as e:
        return e.code, e.read().decode()


# ---------------------------------------------------------------- a small Kubernetes client (kubectl works too)
class Kube:
    KINDS = {"Namespace": ("api/v1", "namespaces"), "ServiceAccount": ("api/v1", "serviceaccounts"), "Service": ("api/v1", "services"),
             "Pod": ("api/v1", "pods"), "Job": ("apis/batch/v1", "jobs"), "Deployment": ("apis/apps/v1", "deployments"),
             "NetworkPolicy": ("apis/networking.k8s.io/v1", "networkpolicies")}

    def __init__(self):
        if not OUT["eks_cluster"]:
            raise SystemExit("EKS is behind a cost gate: set enable_eks = true and run terraform apply")
        c = S.client("eks").describe_cluster(name=OUT["eks_cluster"])["cluster"]
        self.url = c["endpoint"]
        self.ctx = ssl.create_default_context(cadata=base64.b64decode(c["certificateAuthority"]["data"]).decode())
        self.token = json.loads(subprocess.run(["aws", "eks", "get-token", "--region", REGION, "--cluster-name", OUT["eks_cluster"]],
                                               capture_output=True, text=True, check=True).stdout)["status"]["token"]

    def call(self, method, path, body=None, ctype="application/json"):
        req = urllib.request.Request(f"{self.url}/{path}", data=body.encode() if body else None, method=method,
                                     headers={"Authorization": f"Bearer {self.token}", "Content-Type": ctype})
        try:
            with urllib.request.urlopen(req, context=self.ctx, timeout=30) as r:
                return r.status, r.read().decode()
        except urllib.error.HTTPError as e:
            return e.code, e.read().decode()

    def path(self, kind, name="", ns=NS):
        api, plural = self.KINDS[kind]
        return f"{api}/" + ("" if kind == "Namespace" else f"namespaces/{ns}/") + plural + (f"/{name}" if name else "")

    def apply(self, file):
        text = open(os.path.join(LAB, "k8s", file), encoding="utf-8").read()
        for k, v in {"REGISTRY": REG, "NAME": NAME, "BUCKET": BUCKET}.items():
            text = text.replace("${" + k + "}", v)
        for doc in re.split(r"^---$", text, flags=re.M):
            kind = re.search(r"^kind: (\w+)", doc, re.M)[1]
            name = re.search(r"^metadata:\s*(?:\{ )?name: ([\w-]+)|^  name: ([\w-]+)", doc, re.M)
            name = name[1] or name[2]
            code, r = self.call("PATCH", self.path(kind, name) + "?fieldManager=lab&force=true", doc, "application/apply-patch+yaml")
            print(f"  {kind.lower()}/{name} {'applied' if code < 300 else r[:300]}", flush=True)

    def pod(self, name, script, sa="default", image=None, labels=None, wait=150, **sec):
        """Run one short pod, return its log, delete it."""
        body = {"apiVersion": "v1", "kind": "Pod", "metadata": {"name": name, "labels": labels or {}}, "spec": {
            "serviceAccountName": sa, "restartPolicy": "Never",
            "securityContext": {"runAsNonRoot": True, "runAsUser": 1000, "seccompProfile": {"type": "RuntimeDefault"}},
            "containers": [{"name": "c", "image": image or f"{REG}/{NAME}-public/aws-cli/aws-cli:latest", "command": ["sh", "-c", script],
                            "env": [{"name": "HOME", "value": "/tmp"}],
                            "securityContext": sec or {"allowPrivilegeEscalation": False, "capabilities": {"drop": ["ALL"]}}}]}}
        code, r = self.call("POST", self.path("Pod"), json.dumps(body))
        if code >= 300:
            return "REFUSED: " + json.loads(r)["message"]
        end = time.time() + wait
        phase = ""
        while time.time() < end and phase not in ("Succeeded", "Failed"):
            time.sleep(2)
            phase = json.loads(self.call("GET", self.path("Pod", name))[1])["status"]["phase"]
        log = self.call("GET", self.path("Pod", name) + "/log")[1].strip()
        self.call("DELETE", self.path("Pod", name))
        return log or f"(no output, pod {phase})"


# ---------------------------------------------------------------- commands
def images():
    b = cb.start_build(projectName=OUT["build_project"])["build"]["id"]
    print("  build", b.split(":")[0])
    phase = None
    while True:
        x = cb.batch_get_builds(ids=[b])["builds"][0]
        if x["currentPhase"] != phase:
            phase = x["currentPhase"]
            print(f"  {phase}", flush=True)
        if x["buildStatus"] != "IN_PROGRESS":
            break
        time.sleep(5)
    print("  result", x["buildStatus"])
    if x["buildStatus"] != "SUCCEEDED":
        for p in x["phases"]:
            for c in p.get("contexts", []):
                if c.get("message"):
                    print("  ", p["phaseType"], c["message"][:300])
        raise SystemExit(1)
    for s in ("rates", "claims"):  # don't wait for ECS's own retry
        ecs.update_service(cluster=NAME, service=s, forceNewDeployment=True)
        ecs.get_waiter("services_stable").wait(cluster=NAME, services=[s], WaiterConfig={"Delay": 8, "MaxAttempts": 40})
        print(f"  ECS service {s} is stable", flush=True)


def status():
    for s in ecs.describe_services(cluster=NAME, services=["claims", "rates"])["services"]:
        print(f"  ECS       {s['serviceName']:<10} {s['runningCount']}/{s['desiredCount']} tasks on {s.get('launchType', 'FARGATE')}")
    for a in ecs.list_services(cluster=NAME, resourceManagementType="ECS")["serviceArns"]:
        if a.endswith("/portal"):
            print("  Express   portal     service exists")
    f = lam.get_function_configuration(FunctionName=OUT["function_name"])
    print(f"  Lambda    {'receipts':<10} {f['State']}, {f['Runtime']}, runs only when a file arrives")
    if OUT["eks_cluster"]:
        k = Kube()
        for n in json.loads(k.call("GET", "api/v1/nodes")[1])["items"]:
            print(f"  EKS       node       {n['status']['nodeInfo']['kubeletVersion']} {n['metadata']['labels']['node.kubernetes.io/instance-type']}")
        for p in json.loads(k.call("GET", k.path("Pod"))[1]).get("items", []):
            print(f"  EKS       {NS}  {p['metadata']['name']:<34} {p['status']['phase']}")
    else:
        print("  EKS       off (enable_eks = false)")


def registry():
    tok = ecr.get_authorization_token()["authorizationData"][0]["authorizationToken"]
    repo = f"{NAME}-public/docker/library/python"
    for tag in ("3.11-alpine", "3.12-alpine", "3.14-alpine", "3.13-alpine"):
        req = urllib.request.Request(f"https://{REG}/v2/{repo}/manifests/{tag}", headers={"Authorization": f"Basic {tok}",
              "Accept": "application/vnd.oci.image.index.v1+json, application/vnd.docker.distribution.manifest.list.v2+json"})
        try:
            with urllib.request.urlopen(req, timeout=60) as r:
                print(f"  pulled {repo}:{tag} -> HTTP {r.status}, sha256:{hashlib.sha256(r.read()).hexdigest()[:12]}…", flush=True)
        except urllib.error.HTTPError as e:
            print(f"  {tag}: HTTP {e.code} {e.read()[:200]}")
    time.sleep(15)
    print("  repositories made by the first pull:")
    for r in ecr.describe_repositories()["repositories"]:
        if r["repositoryName"].startswith(f"{NAME}-public"):
            has = "lifecycle rule from the template"
            try:
                ecr.get_lifecycle_policy(repositoryName=r["repositoryName"])
            except ClientError:
                has = "no lifecycle rule"
            print(f"    {r['repositoryName']}: {has}")
    tagged = [i for i in ecr.describe_images(repositoryName=repo)["imageDetails"] if i.get("imageTags")]
    print("  tags in the cache now:", ", ".join(sorted(t for i in tagged for t in i["imageTags"])))
    try:
        ecr.start_lifecycle_policy_preview(repositoryName=repo)
    except ecr.exceptions.LifecyclePolicyPreviewInProgressException:
        pass
    for _ in range(30):
        time.sleep(3)
        p = ecr.get_lifecycle_policy_preview(repositoryName=repo)
        if p["status"] != "IN_PROGRESS":
            break
    print(f"  lifecycle preview ({p['status']}): the rule would remove {p['summary'].get('expiringImageTotalCount', 0)} images")
    for i in p["previewResults"]:
        if i.get("imageTags"):
            print(f"    would remove {', '.join(i['imageTags'])}")


def claims():
    for path in ("/health", "/estimate?damage=hail", "/estimate?damage=spoiler", "/assist?damage=hail"):
        print(f"  GET {path}\n    {' '.join(map(str, get(OUT['claims_url'] + path, 40)))}")


def receipts():
    name = f"r-{int(time.time())}.csv"
    t0 = time.time()
    s3.put_object(Bucket=BUCKET, Key=f"receipts/in/{name}", Body=b"item,usd\nbonnet,640.50\npaint,310\nlabour,900\n")
    print(f"  uploaded receipts/in/{name}")
    for _ in range(40):
        try:
            print("  function wrote", s3.get_object(Bucket=BUCKET, Key=f"receipts/out/{name}.json")["Body"].read().decode(), f"after {time.time() - t0:.1f} s")
            break
        except s3.exceptions.NoSuchKey:
            time.sleep(0.5)


def model():
    k = Kube()
    k.apply("namespace.yaml")
    k.apply("model-loader.yaml")
    t0 = time.time()
    while True:
        st = json.loads(k.call("GET", k.path("Job", "model-loader"))[1])["status"]
        if st.get("succeeded"):
            break
        if st.get("failed", 0) > 2 or time.time() - t0 > 600:
            raise SystemExit(f"model loader: {st}")
        time.sleep(5)
    size = s3.head_object(Bucket=BUCKET, Key="models/model.gguf")["ContentLength"]
    print(f"  model in the bucket: {size / 1e6:.0f} MB, {time.time() - t0:.0f} s", flush=True)
    k.apply("inference.yaml")
    while not json.loads(k.call("GET", k.path("Deployment", "inference"))[1])["status"].get("readyReplicas"):
        if time.time() - t0 > 900:
            raise SystemExit("inference isn't ready")
        time.sleep(5)
    print(f"  model server ready after {time.time() - t0:.0f} s")


CALL = """curl -s -m 60 http://inference:8080/v1/chat/completions -H 'Content-Type: application/json' -d '{"max_tokens":60,"temperature":0,"messages":[{"role":"user","content":"In one plain sentence, tell a customer their hail claim has a repair estimate of 1850 US dollars."}]}' || echo "no connection (curl exit $?)" """


def ask():
    t0 = time.time()
    r = Kube().pod("ask", CALL, labels={"model-client": "yes"})
    try:
        d = json.loads(r)
        print("  EKS, our own model:   ", d["choices"][0]["message"]["content"].strip(), f"({d['usage']['completion_tokens']} tokens)")
    except (ValueError, KeyError):
        print("  EKS:", r[:300])
    print("  ECS, Bedrock:         ", get(OUT["claims_url"] + "/assist?damage=hail", 40)[1])


def identity():
    k = Kube()
    script = f"aws sts get-caller-identity --query Arn --output text 2>&1 | tail -n 1; aws s3api head-object --bucket {BUCKET} --key models/model.gguf --query ContentLength --output text 2>&1 | tail -n 1"
    cases = [("inference", "its role may read models/"), ("reports", "its role may read reports/ only"), ("default", "no role associated")]
    with ThreadPoolExecutor(3) as p:
        logs = list(p.map(lambda c: k.pod(f"who-{c[0]}", script, sa=c[0]), cases))
    for (sa, why), log in zip(cases, logs):
        print(f"  service account {sa} ({why})")
        for line in log.splitlines():
            print("    " + line)


def express(what="up"):
    arn = f"arn:aws:ecs:{REGION}:{REG.split('.')[0]}:service/{NAME}/portal"
    if what == "down":
        ecs.delete_express_gateway_service(serviceArn=arn)
        print("  delete requested")
        for _ in range(80):
            st = [s["status"] for s in ecs.describe_services(cluster=NAME, services=["portal"])["services"]]
            if not st or st == ["INACTIVE"]:
                return print("  portal is gone")
            time.sleep(10)
        return print("  still deleting:", st)
    cmd = ["aws", "ecs", "create-express-gateway-service", "--region", REGION, "--cluster", NAME, "--service-name", "portal",
           "--execution-role-arn", OUT["express"]["execution"], "--infrastructure-role-arn", OUT["express"]["infrastructure"],
           "--primary-container", json.dumps({"image": f"{REG}/{NAME}/claims:1.0.0", "containerPort": 8000}),
           "--health-check-path", "/health", "--cpu", "256", "--memory", "512",
           "--network-configuration", json.dumps({"subnets": OUT["subnets"]}),
           "--scaling-target", json.dumps({"minTaskCount": 1, "maxTaskCount": 2})]
    print("  one command: aws ecs create-express-gateway-service --service-name portal …")
    live = [s for s in ecs.describe_services(cluster=NAME, services=["portal"])["services"] if s["status"] == "ACTIVE"]
    if live:
        print("  portal already exists, checking it")
        t0 = live[0]["createdAt"].timestamp()
    else:
        r = subprocess.run(cmd, capture_output=True, text=True)
        if r.returncode:
            raise SystemExit(r.stderr)
        t0 = time.time()
    url, stop = None, time.time() + 1200
    # Don't look the name up until the service is steady: ask too early and your router remembers "no such name".
    while time.time() < stop:
        d = ecs.describe_services(cluster=NAME, services=["portal"])["services"][0]
        if d["runningCount"] and any("steady state" in e["message"] for e in d["events"]):
            break
        time.sleep(10)
    print(f"  steady after {(d['events'][0]['createdAt'].timestamp() - t0) / 60:.1f} minutes")
    while time.time() < stop:
        d = ecs.describe_express_gateway_service(serviceArn=arn)["service"]
        eps = [i["endpoint"] for c in d.get("activeConfigurations", []) for i in c.get("ingressPaths", [])]
        if eps:
            url = eps[0] if eps[0].startswith("http") else "https://" + eps[0]
            try:
                code, body = get(url + "/health", 8)
                if code == 200:
                    print(f"  {url}\n  {body}\n  answering, with HTTPS")
                    return
            except Exception:
                pass
        time.sleep(10)
    raise SystemExit(f"not answering yet: {url} (if the name doesn't resolve, try it from another network or wait 15 minutes)")


def stress():
    k = Kube()
    print("  1. a privileged pod in the data science namespace")
    print("    ", k.pod("root-please", "id", privileged=True)[:330])
    print("  2. a pod without the client label calls the model")
    print("    ", k.pod("stranger", CALL.replace("-m 60", "-m 8"))[:200])
    print("  3. somebody pushes a different image under the tested tag claims:1.0.0")
    img = ecr.batch_get_image(repositoryName=f"{NAME}/claims", imageIds=[{"imageTag": "1.0.0"}])["images"][0]
    m = dict(json.loads(img["imageManifest"]), annotations={"changed": "yes"})
    try:
        ecr.put_image(repositoryName=f"{NAME}/claims", imageTag="1.0.0", imageManifest=json.dumps(m), imageManifestMediaType=img["imageManifestMediaType"])
        print("     ACCEPTED: the tag was replaced")
    except ClientError as e:
        print("    ", e.response["Error"]["Code"], "-", re.sub(r"\d{12}", "<ACCOUNT_ID>", e.response["Error"]["Message"])[:200])


def cleanup():
    try:
        express("down")
    except ClientError as e:
        print("  portal:", e.response["Error"]["Code"])
    for r in ecr.describe_repositories()["repositories"]:
        if r["repositoryName"].startswith(f"{NAME}-public/"):
            ecr.delete_repository(repositoryName=r["repositoryName"], force=True)
            print("  deleted cached repository", r["repositoryName"])
    logs = S.client("logs")
    for g in logs.describe_log_groups(logGroupNamePattern=NAME)["logGroups"]:
        if "portal" in g["logGroupName"]:
            logs.delete_log_group(logGroupName=g["logGroupName"])
            print("  deleted log group", g["logGroupName"])


if __name__ == "__main__":
    if len(sys.argv) < 2 or sys.argv[1] not in globals():
        raise SystemExit(__doc__)
    globals()[sys.argv[1]](*sys.argv[2:])
