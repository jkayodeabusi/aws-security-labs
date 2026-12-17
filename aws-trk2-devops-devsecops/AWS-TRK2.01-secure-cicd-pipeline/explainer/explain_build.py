"""When a build fails: code summarises the log, then a Bedrock model explains it.

The summary (failed tests, first error line, commit) is built by code and is
always written. The model's explanation is added only if the call succeeds;
otherwise the error is recorded as it was returned.
"""
import json
import os
import re

import boto3

logs = boto3.client("logs")
bedrock = boto3.client("bedrock-runtime")
MODEL = os.environ["MODEL_ID"]


def tail(group, stream, n=300):
    ev = logs.get_log_events(logGroupName=group, logStreamName=stream, limit=n, startFromHead=False)["events"]
    return [e["message"].rstrip() for e in ev]


def summarise(lines):
    failed = sorted({m.group(1) for l in lines for m in [re.search(r"FAILED (\S+::\S+)", l)] if m})
    errors = [l.strip() for l in lines if re.search(r"^E\s+|Error:|error:", l)][:5]
    result = next((l.strip() for l in reversed(lines) if re.search(r"=+ .*(failed|passed|error).* =+", l)), None)
    phase = next((l.strip() for l in reversed(lines) if ("Phase complete" in l and "FAILED" in l) or l.startswith("Error in ")), None)
    return {"failed_tests": failed, "first_errors": errors, "pytest_result": result, "failed_phase": phase}


def handler(event, _ctx):
    d = event["detail"]
    info = d.get("additional-information", {})
    lg = info.get("logs", {})
    lines = tail(lg["group-name"], lg["stream-name"]) if lg.get("stream-name") else []
    out = {
        "build_id": d.get("build-id", "").split("/")[-1],
        "project": d.get("project-name"),
        "status": d.get("build-status"),
        "source_version": info.get("source-version"),
        "code_summary": summarise(lines),
    }
    prompt = ("A CI build failed. Using only these facts, explain the likely cause to the developer in three short "
              "sentences and name the one file to look at. Facts: " + json.dumps(out["code_summary"]))
    try:
        r = bedrock.converse(modelId=MODEL, messages=[{"role": "user", "content": [{"text": prompt}]}],
                             inferenceConfig={"maxTokens": 200})
        out["model_explanation"] = r["output"]["message"]["content"][0]["text"]
    except Exception as e:  # recorded, never hidden
        out["model_explanation"] = None
        out["model_error"] = f"{type(e).__name__}: {e}"[:300]
    print(json.dumps({"build_explainer": out}))
    return out
