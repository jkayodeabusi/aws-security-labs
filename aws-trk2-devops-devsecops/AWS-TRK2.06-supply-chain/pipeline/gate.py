"""The gate. Three checks can stop a release; one only advises.

  1 secrets        a key with a known shape stops it. "Looks random" only advises: too many false alarms.
  2 parts list     an SBOM goes to Amazon Inspector. Known malware stops it. So does a critical or high finding that has a fix.
  3 who may sign   IAM Access Analyzer proves that this gate can't sign.
  4 AI review      a model reads the change. It advises. It never decides.
"""
import json, os, re, subprocess, sys
import boto3

ROOT = os.path.join(os.path.dirname(os.path.abspath(__file__)), "..")
ADVISORY = {"Base64 High Entropy String", "Hex High Entropy String", "Secret Keyword"}


def split_secrets(results):
    """detect-secrets results -> (blocking, advisory). Never returns or prints the secret itself."""
    rows = [(f, x["line_number"], x["type"]) for f, xs in results.items() for x in xs]
    return [r for r in rows if r[2] not in ADVISORY], [r for r in rows if r[2] in ADVISORY]


def sbom(requirements):
    parts = [m.groups() for m in re.finditer(r"^([A-Za-z0-9_.-]+)==([\w.]+)", requirements, re.M)]
    return {"bomFormat": "CycloneDX", "specVersion": "1.5", "version": 1, "components": [
        {"bom-ref": f"{n}@{v}", "type": "library", "name": n, "version": v, "purl": f"pkg:pypi/{n.lower()}@{v}"} for n, v in parts]}


def split_findings(vulns, names={}):
    """Inspector's answer -> (blocking, advisory). CWE-506 is embedded malicious code."""
    block, advise = [], []
    for v in vulns:
        sev = {r.get("severity") for r in v.get("ratings", [])}
        malware = v["id"].startswith("MAL-") or 506 in (v.get("cwes") or [])
        fixed = any(p.get("name", "").startswith("amazon:inspector:sbom_scanner:fixed_version") for p in v.get("properties", []))
        level = "MALWARE" if malware else next((s for s in ("critical", "high", "medium", "low") if s in sev), "unrated")
        row = (level, v["id"], names.get(v["affects"][0]["ref"], v["affects"][0]["ref"]))
        (block if malware or (level in ("critical", "high") and fixed) else advise).append(row)
    order = ["MALWARE", "critical", "high", "medium", "low", "unrated"]
    return sorted(block, key=lambda r: order.index(r[0])), sorted(advise, key=lambda r: order.index(r[0]))


def main():
    os.chdir(ROOT)
    stop = []
    print("GATE 1 secrets")
    r = json.loads(subprocess.run(["detect-secrets", "scan", "--all-files", "--no-verify", "app", "pipeline"], capture_output=True, text=True, check=True).stdout)
    block, advise = split_secrets(r["results"])
    for f, line, kind in block:
        print(f"GATE   BLOCK  {kind} in {f} line {line} (value not shown)")
    print(f"GATE   {len(block)} blocking, {len(advise)} advisory")
    stop += ["a secret is in the commit"] if block else []

    print("GATE 2 parts list")
    bom = sbom(open("app/service/requirements.txt", encoding="utf-8").read())
    answer = boto3.client("inspector-scan").scan_sbom(sbom=bom, outputFormat="CYCLONE_DX_1_5")["sbom"]
    block, advise = split_findings(answer.get("vulnerabilities", []), {c["bom-ref"]: f"{c['name']}=={c['version']}" for c in answer["components"]})
    for level, i, ref in block[:6]:
        print(f"GATE   BLOCK  {level:8} {i:20} {ref}")
    print(f"GATE   {len(bom['components'])} parts: {len(block)} blocking, {len(advise)} advisory")
    boto3.client("s3").put_object(Bucket=os.environ["BUCKET"], Key=f"sbom/{os.environ.get('CODEBUILD_RESOLVED_SOURCE_VERSION', 'x')[:40]}.json", Body=json.dumps(answer))
    if block:
        stop.append("malware in the parts list" if block[0][0] == "MALWARE" else "a serious finding that has a fix")

    print("GATE 3 who may sign")
    me = boto3.client("sts").get_caller_identity()["Arn"]
    policy = open("pipeline/gate-policy.json", encoding="utf-8").read()
    ok = boto3.client("accessanalyzer").check_access_not_granted(policyDocument=policy, policyType="IDENTITY_POLICY", access=[{"actions": ["signer:SignPayload", "signer:StartSigningJob"]}])["result"]
    print(f"GATE   {me.split('/')[1]} can sign: {'no (PASS)' if ok == 'PASS' else 'YES'}")
    stop += ["the gate itself could sign"] if ok != "PASS" else []

    print("GATE 4 AI review, advisory")
    try:
        m = boto3.client("bedrock-runtime").converse(modelId=os.environ["REVIEW_MODEL"], messages=[{"role": "user", "content": [{"text":
            "In two sentences, name the biggest security risk in this change:\n" + open("app/service/requirements.txt").read() + open("app/service/app.py").read()}]}])
        print("GATE  ", m["output"]["message"]["content"][0]["text"][:300].replace("\n", " "))
    except Exception as e:
        print(f"GATE   no review ({type(e).__name__}): the release doesn't depend on it")

    print("GATE RESULT", "STOPPED: " + "; ".join(stop) if stop else "PASSED")
    sys.exit(1 if stop else 0)


if __name__ == "__main__":
    main()
