"""ObttivityAI /inference (AWS-TRK1.05). Calls the model and publishes the ESTIMATED cost of every call as a
CloudWatch metric (embedded metric format), so the spend alarm and circuit breaker work even when the
model is unavailable. Without Bedrock quota it answers with a clearly labelled stand-in."""
import json, os, time
import boto3
from botocore.config import Config

MODEL = os.environ["MODEL_ID"]
NS = os.environ.get("METRIC_NAMESPACE", "ObttivityAI")
FN = os.environ.get("AWS_LAMBDA_FUNCTION_NAME", "inference")
PRICE_PER_1K = 0.0006  # illustrative blended $ per 1,000 tokens for the estimate; set yours
# Fail fast: a throttled or unavailable model must not hold a paying customer's request through retries.
br = boto3.client("bedrock-runtime", config=Config(retries={"max_attempts": 1, "mode": "standard"},
                                                   connect_timeout=3, read_timeout=20))


def emit(tokens, cost, mode):
    print(json.dumps({"_aws": {"Timestamp": int(time.time() * 1000), "CloudWatchMetrics": [{
        "Namespace": NS, "Dimensions": [["Function"]],
        "Metrics": [{"Name": "EstimatedCostUSD", "Unit": "None"}, {"Name": "Tokens", "Unit": "Count"}]}]},
        "Function": FN, "EstimatedCostUSD": cost, "Tokens": tokens, "mode": mode}))


def handler(event, _ctx):
    body = json.loads(event.get("body") or "{}")
    prompt = str(body.get("prompt", "Summarise the benefits of rate limiting in one sentence."))[:4000]
    try:
        r = br.converse(modelId=MODEL, messages=[{"role": "user", "content": [{"text": prompt}]}],
                        inferenceConfig={"maxTokens": 200})
        text, tokens, mode = r["output"]["message"]["content"][0]["text"], r["usage"]["totalTokens"], "bedrock"
    except Exception as e:  # no quota / no access: a labelled stand-in, with a realistic token estimate
        text = f"[STAND-IN ANSWER: the model was not called ({type(e).__name__})]"
        tokens, mode = 250 + len(prompt) // 4, f"stand-in ({type(e).__name__})"
    cost = round(tokens / 1000 * PRICE_PER_1K, 6)
    emit(tokens, cost, mode)
    return {"statusCode": 200, "headers": {"Content-Type": "application/json"},
            "body": json.dumps({"answer": text, "tokens": tokens, "estimated_cost_usd": cost, "model": mode})}
