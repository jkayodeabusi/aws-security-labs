"""Target of the pipe. One OpsItem per cause: the same cause seen again doesn't open a second one."""
import json, os
import boto3
from botocore.exceptions import ClientError
ssm = boto3.client("ssm")


def handler(events, context):
    causes = {}
    for e in events:
        a = json.loads(e["body"]) if isinstance(e["body"], str) else e["body"]
        causes.setdefault((a["cause"], a["severity"]), []).append(a["text"])
    for (cause, sev), texts in causes.items():
        try:
            ssm.create_ops_item(Title=f"{cause}: {texts[0]}"[:1000], Description=f"{len(texts)} alerts in this batch", Source="alerts", Severity="1" if sev == "critical" else "2",
                                OperationalData={"/aws/dedup": {"Value": json.dumps({"dedupString": f"{os.environ['NAME']}-{cause}"}), "Type": "SearchableString"}})
            print(json.dumps({"opened": cause, "alerts": len(texts)}))
        except ClientError as x:
            if x.response["Error"]["Code"] != "OpsItemAlreadyExistsException":
                raise
            print(json.dumps({"already_open": cause, "alerts": len(texts)}))
