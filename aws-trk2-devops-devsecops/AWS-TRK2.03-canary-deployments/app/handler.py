"""Lambda version of the estimate service. Which prompt and model write the customer's summary comes from AWS AppConfig,
so the wording can change without a code release."""
import json
import os
import urllib.request

import boto3

import estimate

AGENT = "http://localhost:2772/applications/{}/environments/{}/configurations/{}?flag=summary_prompt"


def prompt_for(claim):
    """Ask the AppConfig agent which prompt this claim gets. The claim ID is the context, so a claim always gets the same one."""
    url = AGENT.format(os.environ["APPCONFIG_APP"], os.environ["APPCONFIG_ENV"], os.environ["APPCONFIG_PROFILE"])
    req = urllib.request.Request(url, headers={"Context": f"claimId={claim}"})
    with urllib.request.urlopen(req, timeout=5) as r:
        return json.loads(r.read())


def handler(event, _context):
    result = estimate.estimate(event.get("claim"), event.get("damage"))
    flag = prompt_for(result["claim"])
    # A prompt without these placeholders can't be filled in. Fail loudly: the alarm turns it into a rollback.
    text = flag["prompt"]
    if "{claim}" not in text or "{amount}" not in text:
        raise RuntimeError(f"prompt {flag['prompt_version']} has no placeholder for the claim or the amount")
    text = text.replace("{claim}", result["claim"]).replace("{amount}", str(result["estimate_usd"]))
    result.update(prompt_version=flag["prompt_version"], model=flag["model"], variant=flag.get("_variant"))
    if event.get("write_summary"):  # off for the load test, so the test doesn't call the model hundreds of times
        try:
            out = boto3.client("bedrock-runtime").converse(
                modelId=flag["model"], messages=[{"role": "user", "content": [{"text": text}]}],
                inferenceConfig={"maxTokens": 120})
            result["summary"] = out["output"]["message"]["content"][0]["text"]
        except Exception as e:
            result["summary_error"] = f"{type(e).__name__}: {str(e)[:160]}"
    return result
