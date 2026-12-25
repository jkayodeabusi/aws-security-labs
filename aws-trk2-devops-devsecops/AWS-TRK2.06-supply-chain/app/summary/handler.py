"""Writes one friendly line about a claim. The prompt ships inside the signed zip, so nobody can change it after the build."""
import json, os
from pathlib import Path
import boto3
from botocore.config import Config

PROMPT = (Path(__file__).parent / "prompt.txt").read_text(encoding="utf-8").strip()


def handler(event, context):
    s = boto3.client("secretsmanager").get_secret_value(SecretId=os.environ["SECRET_ID"])  # read when it runs, never stored in code
    out = {"prompt": PROMPT, "partner_token": f"{len(s['SecretString'])} characters", "token_version": s["VersionId"][:8]}
    try:
        m = boto3.client("bedrock-runtime", config=Config(retries={"max_attempts": 1}))
        r = m.converse(modelId=os.environ["MODEL_ID"], system=[{"text": PROMPT}], messages=[{"role": "user", "content": [{"text": event.get("claim", "")}]}])
        out["sentence"] = r["output"]["message"]["content"][0]["text"]
    except Exception as e:  # the claim still gets an answer
        out["sentence"], out["model_error"] = "We have your claim and will be in touch.", type(e).__name__
    return out
