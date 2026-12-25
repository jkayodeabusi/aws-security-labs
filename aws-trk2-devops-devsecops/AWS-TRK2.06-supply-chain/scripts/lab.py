"""AWS-TRK2.06 lab driver.

  python scripts/lab.py <command>

Commands
  signing                       turn on signing in the registry: every image pushed to .../app is signed
  release clean|vulnerable|backdoor|secret
                                send a commit through the pipeline and show what the gate said
  status                        the newest image, its signature, and the function's signature
  tamper                        change one sentence of the prompt inside the signed zip, and try to release it
  invoke                        run the function: it reads its secret when it runs
  rotate                        a new partner token, with no new release
  confusion                     our own package name, and why a public copy can't replace it
  cluster                       EKS: install the signature checker and the two rules (about 4 minutes)
  policy                        only the rules of the cluster, after you change k8s/policy.yaml
  stranger                      another pod tries to reach the checker: no connection
  deploy signed|unsigned|public start one pod from each kind of image
  revoke                        withdraw the newest image's signature, then try to start it again
  cleanup                       delete what Terraform doesn't know about
"""
import base64, io, json, os, re, secrets, ssl, string, subprocess, sys, time, urllib.error, urllib.request, zipfile
import boto3
from botocore.exceptions import ClientError

HERE = os.path.dirname(os.path.abspath(__file__))
LAB = os.path.dirname(HERE)
OUT = {k: v["value"] for k, v in json.loads(subprocess.run(["terraform", f"-chdir={LAB}/terraform", "output", "-json"],
       capture_output=True, text=True, check=True).stdout).items()}
REGION = "us-east-1"
S = boto3.Session(region_name=REGION)
ecr, s3, lam, cp, cb, logs, signer, sm, iam, ca = (S.client(n) for n in ("ecr", "s3", "lambda", "codepipeline", "codebuild", "logs", "signer", "secretsmanager", "iam", "codeartifact"))
NAME, REG, BUCKET, FN = OUT["name"], OUT["registry"], OUT["bucket"], OUT["function"]
APP, SANDBOX = f"{NAME}/app", f"{NAME}/sandbox"


def say(*a):
    print(" ", *a, flush=True)


# ---------------------------------------------------------------- signing
def rules():
    try:
        return ecr.get_signing_configuration()["signingConfiguration"]["rules"]
    except ClientError as e:
        if "NotFound" in e.response["Error"]["Code"]:
            return []
        raise


def signing():
    mine = {"signingProfileArn": OUT["image_profile_arn"], "repositoryFilters": [{"filter": APP, "filterType": "WILDCARD_MATCH"}]}
    keep = [r for r in rules() if NAME.replace("-", "_") not in r["signingProfileArn"]]  # other rules in this registry stay
    ecr.put_signing_configuration(signingConfiguration={"rules": keep + [mine]})
    say(f"every push to {APP} is now signed with profile {mine['signingProfileArn'].split('/')[-1]}")
    say(f"{SANDBOX} isn't in the rule, so its images stay unsigned")


def newest(repo=APP):
    d = [i for p in ecr.get_paginator("describe_images").paginate(repositoryName=repo) for i in p["imageDetails"] if i.get("imageTags")]
    if not d:
        raise SystemExit(f"  no image in {repo} yet: run  release clean")
    i = max(d, key=lambda i: i["imagePushedAt"])
    return i["imageTags"][0], i["imageDigest"]


def status():
    tag, digest = newest()
    say(f"image     {APP}:{tag}  {digest[:19]}…")
    for x in ecr.describe_image_signing_status(repositoryName=APP, imageId={"imageDigest": digest})["signingStatuses"]:
        say(f"signature {x['status']} by {x['signingProfileArn'].split('/')[-1]}")
    c = lam.get_function(FunctionName=FN)["Configuration"]
    say(f"function  {FN}: signed by {c.get('SigningProfileVersionArn', 'nobody').split('/')[-2]}, last changed {c['LastModified'][:19]}")
    p = lam.get_code_signing_config(CodeSigningConfigArn=lam.get_function_code_signing_config(FunctionName=FN)["CodeSigningConfigArn"])["CodeSigningConfig"]
    say(f"rule      untrusted code on deployment: {p['CodeSigningPolicies']['UntrustedArtifactOnDeployment']}")


# ---------------------------------------------------------------- the pipeline
def bundle(kind):
    """The 'commit': this folder, with one change made in memory. The bad versions are never written to disk or installed."""
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w", zipfile.ZIP_DEFLATED) as z:
        for top in ("app", "pipeline"):
            for d, _, fs in os.walk(os.path.join(LAB, top)):
                for f in fs:
                    if "__pycache__" in d or f.startswith("test_") or f == "gate-policy.json":
                        continue
                    p = os.path.join(d, f); text = open(p, encoding="utf-8").read()
                    if f == "requirements.txt" and kind == "backdoor":
                        text += "litellm==1.82.8\n"
                    if f == "requirements.txt" and kind == "vulnerable":
                        text = re.sub(r"requests==\S+", "requests==2.19.1", text)
                    if f == "app.py" and kind == "secret":  # a made-up key with the right shape; it opens nothing
                        text += '\nAWS_KEY = "AKIA' + "".join(secrets.choice(string.ascii_uppercase + "234567") for _ in range(16)) + '"\n'
                    z.writestr(os.path.relpath(p, LAB).replace(os.sep, "/"), text)
        z.writestr("pipeline/gate-policy.json", json.dumps(iam.get_role_policy(RoleName=f"{NAME}-gate", PolicyName="only-its-job")["PolicyDocument"]))
    return b.getvalue()


WHAT = {"clean": "the normal release", "vulnerable": "requests 2.19.1, from 2018", "backdoor": "one new line: litellm==1.82.8, a release that carried malware",
        "secret": "an access key left in app.py"}


def release(kind="clean"):
    if not any(OUT["image_profile_arn"] == r["signingProfileArn"] for r in rules()):
        raise SystemExit("  run  signing  first, or the image won't be signed")
    s3.put_object(Bucket=BUCKET, Key="source/source.zip", Body=bundle(kind))
    e = cp.start_pipeline_execution(name=OUT["pipeline"])["pipelineExecutionId"]
    time.sleep(6)  # the new run takes a moment to show up
    say(f"commit: {WHAT[kind]}")
    t0, seen = time.time(), {}
    while True:
        for a in cp.list_action_executions(pipelineName=OUT["pipeline"], filter={"pipelineExecutionId": e})["actionExecutionDetails"]:
            if seen.get(a["stageName"]) != a["status"]:
                seen[a["stageName"]] = a["status"]
                say(f"{int(time.time() - t0) // 60}:{int(time.time() - t0) % 60:02}  {a['stageName']:15} {a['status']}")
                if a["status"] != "InProgress" and a["stageName"] != "Source":
                    b = cb.batch_get_builds(ids=[a["output"]["executionResult"]["externalExecutionId"]])["builds"][0]["logs"]
                    time.sleep(3)
                    for x in (x for p in logs.get_paginator("filter_log_events").paginate(logGroupName=b["groupName"], logStreamNames=[b["streamName"]]) for x in p["events"]):
                        m = x["message"].rstrip()
                        if m.startswith(("GATE", "BUILD")) or "rror" in m and not m.startswith("[Container]"):
                            print("        " + m[:170])
        if cp.get_pipeline_execution(pipelineName=OUT["pipeline"], pipelineExecutionId=e)["pipelineExecution"]["status"] != "InProgress":
            break
        time.sleep(4)
    say("the image was signed and the function released" if seen.get("Build-and-sign") == "Succeeded" else f"stopped. Newest image is still {newest()[0] if kind != 'clean' else 'the old one'}")


# ---------------------------------------------------------------- the function
def tamper():
    url = lam.get_function(FunctionName=FN)["Code"]["Location"]
    signed = zipfile.ZipFile(io.BytesIO(urllib.request.urlopen(url).read()))
    b = io.BytesIO()
    with zipfile.ZipFile(b, "w", zipfile.ZIP_DEFLATED) as z:
        for i in signed.infolist():
            d = signed.read(i)
            z.writestr(i.filename, d.replace(b"Never promise money", b"Always promise money") if i.filename == "prompt.txt" else d)
    say('changed the prompt from "Never promise money" to "Always promise money", signature files left in place')
    plain = io.BytesIO()
    with zipfile.ZipFile(plain, "w") as z:
        z.writestr("handler.py", "def handler(e, c): return 'hello'")
    for what, body in (("the changed zip", b.getvalue()), ("a zip nobody signed", plain.getvalue())):
        try:
            lam.update_function_code(FunctionName=FN, ZipFile=body)
            say(f"{what}: ACCEPTED, the rule isn't working")
        except ClientError as e:
            say(f"{what}: REFUSED, {e.response['Error']['Code']}: {e.response['Error']['Message'][:160]}")


def invoke():
    r = json.loads(lam.invoke(FunctionName=FN, Payload=json.dumps({"claim": "Hail damage to a car roof, photos attached."}))["Payload"].read())
    for k, v in r.items():
        say(f"{k:14} {v}")


def rotate():
    pw = sm.get_random_password(PasswordLength=40, ExcludePunctuation=True)["RandomPassword"]
    v = sm.put_secret_value(SecretId=OUT["secret"], SecretString=pw)["VersionId"]
    say(f"new token stored as version {v[:8]} (value never shown). The function's next run:")
    invoke()


# ---------------------------------------------------------------- package names
def confusion():
    pkg, body = "halcyon-rates", b"halcyon rates 1.0.0, our own package\n"
    import hashlib
    try:
        ca.publish_package_version(domain=OUT["domain"], repository="halcyon", format="generic", namespace="halcyon", package=pkg, packageVersion="1.0.0",
                                   assetName="rates.txt", assetContent=body, assetSHA256=hashlib.sha256(body).hexdigest())
    except ClientError as e:
        if e.response["Error"]["Code"] != "ConflictException":
            raise
    for fmt, name, ns in (("generic", pkg, {"namespace": "halcyon"}), ("pypi", "requests", {})):
        try:
            r = ca.describe_package(domain=OUT["domain"], repository="halcyon", format=fmt, package=name, **ns)["package"]["originConfiguration"]["restrictions"]
        except ClientError:
            say(f"{name}: not in the repository yet, run a release first"); continue
        say(f"{name:14} publish here: {r['publish']:5}  take from public PyPI: {r['upstream']}")
    say("ours can't be replaced by a public package with the same name; a public one can't be replaced by us")


# ---------------------------------------------------------------- the cluster
class Kube:
    KINDS = {"Namespace": ("api/v1", "namespaces", 0), "ServiceAccount": ("api/v1", "serviceaccounts", 1), "Pod": ("api/v1", "pods", 1), "Job": ("apis/batch/v1", "jobs", 1),
             "ClusterRoleBinding": ("apis/rbac.authorization.k8s.io/v1", "clusterrolebindings", 0), "Role": ("apis/rbac.authorization.k8s.io/v1", "roles", 1),
             "RoleBinding": ("apis/rbac.authorization.k8s.io/v1", "rolebindings", 1), "TrustStore": ("apis/notation.nirmata.io/v1alpha1", "truststores", 0),
             "NetworkPolicy": ("apis/networking.k8s.io/v1", "networkpolicies", 1), "TrustPolicy": ("apis/notation.nirmata.io/v1alpha1", "trustpolicies", 0), "ClusterPolicy": ("apis/kyverno.io/v1", "clusterpolicies", 0),
             "ValidatingAdmissionPolicy": ("apis/admissionregistration.k8s.io/v1", "validatingadmissionpolicies", 0),
             "ValidatingAdmissionPolicyBinding": ("apis/admissionregistration.k8s.io/v1", "validatingadmissionpolicybindings", 0)}

    def __init__(self):
        if not OUT.get("eks_cluster"):
            raise SystemExit("  EKS is behind a cost gate: set enable_eks = true and run terraform apply")
        c = S.client("eks").describe_cluster(name=OUT["eks_cluster"])["cluster"]
        self.url = c["endpoint"]
        self.ctx = ssl.create_default_context(cadata=base64.b64decode(c["certificateAuthority"]["data"]).decode())
        self.token = json.loads(subprocess.run(["aws", "eks", "get-token", "--region", REGION, "--cluster-name", OUT["eks_cluster"]],
                                               capture_output=True, text=True, check=True).stdout)["status"]["token"]

    def call(self, method, path, body=None, ctype="application/json"):
        req = urllib.request.Request(f"{self.url}/{path}", data=body.encode() if body else None, method=method, headers={"Authorization": f"Bearer {self.token}", "Content-Type": ctype})
        try:
            with urllib.request.urlopen(req, context=self.ctx, timeout=60) as r:
                return r.status, r.read().decode()
        except urllib.error.HTTPError as e:
            return e.code, e.read().decode()

    def path(self, kind, name="", ns="claims"):
        api, plural, inside = self.KINDS[kind]
        return f"{api}/" + (f"namespaces/{ns}/" if inside else "") + plural + (f"/{name}" if name else "")

    def apply(self, file, **values):
        text = open(os.path.join(LAB, "k8s", file), encoding="utf-8").read()
        for k, v in values.items():
            text = text.replace("${" + k + "}", v)
        for doc in re.split(r"^---$", text, flags=re.M):
            kind = re.search(r"^kind: (\w+)", doc, re.M)[1]
            meta = re.search(r"^metadata:\n((?:  .*\n)+)", doc, re.M)[1]
            name, ns = re.search(r"name: (\S+)", meta)[1], re.search(r"namespace: (\S+)", meta)
            code, r = self.call("PATCH", self.path(kind, name, ns[1] if ns else "") + "?fieldManager=lab&force=true", doc, "application/apply-patch+yaml")
            if code >= 300:
                raise SystemExit(f"  {kind.lower()}/{name} was NOT applied, so its rule doesn't protect anything: {r[-900:]}")
            say(f"{kind.lower()}/{name} applied")


def cluster():
    k = Kube()
    k.call("DELETE", k.path("Job", "install", "setup") + "?propagationPolicy=Foreground"); time.sleep(3)
    k.apply("install.yaml", REGION=REGION, CHECKER_ROLE=OUT["checker_role"])
    t0 = time.time()
    while time.time() - t0 < 420:
        st = json.loads(k.call("GET", k.path("Job", "install", "setup"))[1]).get("status", {})
        if st.get("succeeded") or any(c["type"] == "Failed" for c in st.get("conditions", [])):
            break
        time.sleep(5)
    say(f"install job: {'succeeded' if st.get('succeeded') else 'FAILED'} after {int(time.time() - t0)} s")
    pods = [p for p in json.loads(k.call("GET", k.path("Pod", ns="setup"))[1])["items"] if p["metadata"].get("labels", {}).get("job-name") == "install"]
    for c in ("fetch-and-check", "kyverno", "checker", "wait"):
        log = k.call("GET", k.path("Pod", pods[-1]["metadata"]["name"], "setup") + f"/log?container={c}&tailLines=3")[1].strip()
        for line in log.split("\n"):
            say(f"  {c:15} {line[:130]}")
    k.call("DELETE", k.path("ClusterRoleBinding", "setup"))
    say("the installer's admin rights are removed")
    policy()


def policy():
    k = Kube()
    with urllib.request.urlopen("https://d2hvyiie56hcat.cloudfront.net/aws-signer-notation-root.cert", timeout=20) as r:  # the root certificate AWS Signer publishes
        cert = "\n".join("    " + x for x in r.read().decode().strip().split("\n"))
    k.apply("policy.yaml", ROOT_CERT=cert, IMAGE_PROFILE=OUT["image_profile_arn"], REGISTRY=REG)


def stranger():
    """Any other pod that tries to talk to the checker gets no connection."""
    k = Kube()
    cmd = "nc -z -w 5 kyverno-notation-aws-svc.kyverno-notation-aws 443 && echo CONNECTED || echo no connection"
    body = {"apiVersion": "v1", "kind": "Pod", "metadata": {"name": "stranger"}, "spec": {"restartPolicy": "Never", "containers": [{"name": "c", "image": "public.ecr.aws/docker/library/alpine:3.22", "command": ["sh", "-c", cmd]}]}}
    k.call("DELETE", k.path("Pod", "stranger", "setup") + "?gracePeriodSeconds=0"); time.sleep(3)
    k.call("POST", k.path("Pod", ns="setup"), json.dumps(body))
    for _ in range(40):
        time.sleep(2)
        if json.loads(k.call("GET", k.path("Pod", "stranger", "setup"))[1])["status"]["phase"] in ("Succeeded", "Failed"):
            break
    say("a pod that isn't Kyverno asks the checker:", k.call("GET", k.path("Pod", "stranger", "setup") + "/log")[1].strip())


def pod(image, name):
    k = Kube()
    body = {"apiVersion": "v1", "kind": "Pod", "metadata": {"name": name}, "spec": {"containers": [{"name": "c", "image": image}]}}
    k.call("DELETE", k.path("Pod", name) + "?gracePeriodSeconds=0"); time.sleep(2)
    code, r = k.call("POST", k.path("Pod"), json.dumps(body))
    r = json.loads(r)
    if code >= 300:
        m = re.sub(r"\s+", " ", r["message"])
        why = "no signature belongs to this image" if "no signature is associated" in m else "the signature was revoked" if "revoked" in m.split("406")[-1] else ""
        rule = next((x for x in ("signed-by-our-build", "only-our-registry") if x in m), "")
        say(f"REFUSED by {rule}: {why}" if rule and why else "REFUSED: " + m[:420]); return
    say("admitted as", r["spec"]["containers"][0]["image"].replace(REG + "/", "")[:80])
    for _ in range(40):
        time.sleep(2)
        ph = json.loads(k.call("GET", k.path("Pod", name))[1])["status"]["phase"]
        if ph != "Pending":
            break
    say("pod is", ph)


def deploy(kind="signed"):
    if kind == "public":
        image = "public.ecr.aws/docker/library/python:3.13-alpine"
    elif kind == "unsigned":
        tag, digest = newest()  # the very same image, copied to a repository the signing rule doesn't cover
        try:
            m = ecr.batch_get_image(repositoryName=APP, imageIds=[{"imageDigest": digest}])["images"][0]
            man = json.loads(m["imageManifest"])
            for layer in [man["config"], *man["layers"]]:
                copy_layer(layer["digest"])
            ecr.put_image(repositoryName=SANDBOX, imageManifest=m["imageManifest"], imageManifestMediaType=m["imageManifestMediaType"], imageTag=tag)
        except ClientError as e:
            if e.response["Error"]["Code"] != "ImageAlreadyExistsException":
                raise
        image = f"{REG}/{SANDBOX}:{tag}"
        say(f"same bytes, pushed by hand: {SANDBOX}:{tag}")
    else:
        image = f"{REG}/{APP}:{newest()[0]}"
    say("start a pod from", image.replace(REG + "/", ""))
    pod(image, kind)


def copy_layer(digest):
    if ecr.batch_check_layer_availability(repositoryName=SANDBOX, layerDigests=[digest])["layers"][:1] and \
       ecr.batch_check_layer_availability(repositoryName=SANDBOX, layerDigests=[digest])["layers"][0]["layerAvailability"] == "AVAILABLE":
        return
    data = urllib.request.urlopen(ecr.get_download_url_for_layer(repositoryName=APP, layerDigest=digest)["downloadUrl"]).read()
    u = ecr.initiate_layer_upload(repositoryName=SANDBOX)
    size = u["partSize"]
    for i in range(0, len(data), size):
        ecr.upload_layer_part(repositoryName=SANDBOX, uploadId=u["uploadId"], partFirstByte=i, partLastByte=min(i + size, len(data)) - 1, layerPartBlob=data[i:i + size])
    ecr.complete_layer_upload(repositoryName=SANDBOX, uploadId=u["uploadId"], layerDigests=[digest])


def revoke():
    tag, digest = newest()
    jobs = [j for p in signer.get_paginator("list_signing_jobs").paginate(platformId="Notation-OCI-SHA384-ECDSA") for j in p["jobs"]
            if j["status"] == "Succeeded" and not j.get("isRevoked") and j.get("profileName") == OUT["image_profile_arn"].split("/")[-1]]
    if not jobs:
        raise SystemExit("  Signer lists no job for that profile")
    j = max(jobs, key=lambda j: j["createdAt"])
    signer.revoke_signature(jobId=j["jobId"], reason="Lab: the build machine was found to be compromised")
    say(f"signature of {APP}:{tag} revoked (signing job {j['jobId'][:8]}). The image itself hasn't changed. Start it again:")
    time.sleep(5)
    pod(f"{REG}/{APP}:{tag}", "revoked")


def cleanup():
    keep = [r for r in rules() if NAME.replace("-", "_") not in r["signingProfileArn"]]
    if keep:
        ecr.put_signing_configuration(signingConfiguration={"rules": keep})
    elif rules():
        ecr.delete_signing_configuration()
    say("signing rule removed")
    print("  now run: terraform -chdir=terraform destroy")


if __name__ == "__main__":
    fns = {f.__name__: f for f in (signing, release, status, tamper, invoke, rotate, confusion, cluster, policy, stranger, deploy, revoke, cleanup)}
    if len(sys.argv) < 2 or sys.argv[1] not in fns:
        sys.exit(__doc__)
    fns[sys.argv[1]](*sys.argv[2:])
