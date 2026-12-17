"""AWS-TRK2.02 AI teammate: explain a blocked change and propose the fix.

Code reads the Hook's verdict (which rule, which resource, the Violation and Fix lines) from the stack events.
Then a model turns that into a corrected snippet. The rule decides; the model only suggests.
  python scripts/fix_assistant.py [stack-name]     (default: trk202-claims-worker, the AI-written CDK app)
"""
import json, os, re, sys
import boto3
from botocore.exceptions import ClientError

sys.path.insert(0, os.path.dirname(os.path.abspath(__file__)))
import lab  # noqa: E402

MODEL = os.environ.get("FIX_MODEL_ID", "us.amazon.nova-lite-v1:0")


def rule_messages():
    """Each rule's Violation and Fix lines, from the rules file in this repo (the same file the Hook reads)."""
    text = open(os.path.join(lab.LAB, "rules", "halcyon.guard"), encoding="utf-8").read()
    msgs = {}
    for m in re.finditer(r"^rule (\w+).*?(?=^rule |\Z)", text, re.M | re.S):
        body = m.group(0)
        v = re.search(r"Violation:\s*(.+)", body); f = re.search(r"Fix:\s*(.+)", body)
        msgs[m.group(1)] = {"violation": v.group(1).strip() if v else "", "fix": f.group(1).strip() if f else ""}
    return msgs


def summarise(stack):
    cfn = lab.developer().client("cloudformation")
    msgs = rule_messages()
    findings = []
    target = cfn.describe_stacks(StackName=stack)["Stacks"][0]["StackId"]
    for f in lab.hook_failures(cfn, target):
        f.update(msgs.get(f["rule"], {}))
        findings.append(f)
    return {"stack": stack, "blocked_resources": findings}


def explain(summary):
    prompt = ("A CloudFormation Guard Hook blocked this change. Using only these findings, write the corrected AWS CDK "
              "(TypeScript) lines for each resource, then one sentence on why. Findings:\n" + json.dumps(summary, indent=1))
    try:
        r = boto3.client("bedrock-runtime", region_name=lab.REGION).converse(
            modelId=MODEL, messages=[{"role": "user", "content": [{"text": prompt}]}],
            inferenceConfig={"maxTokens": 400, "temperature": 0.2})
        return {"model": MODEL, "suggestion": r["output"]["message"]["content"][0]["text"]}
    except ClientError as e:
        return {"model": MODEL, "model_error": f"{e.response['Error']['Code']}: {e.response['Error']['Message']}"}


if __name__ == "__main__":
    stack = sys.argv[1] if len(sys.argv) > 1 else "trk202-claims-worker"
    s = summarise(stack)
    print(json.dumps({"fix_assistant": {"code_summary": s, "model": explain(s)}}, indent=1))
