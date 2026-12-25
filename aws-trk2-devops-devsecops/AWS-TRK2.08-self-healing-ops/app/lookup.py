"""Claims lookup. It reads the address of its database from Parameter Store, so one wrong character there stops it."""
import json, os, time
import boto3
ssm, KNOWN, _c = boto3.client("ssm"), {"claims-db.halcyon.internal"}, {}


def handler(event, context):
    if time.time() - _c.get("t", 0) > 10:
        _c.update(t=time.time(), host=ssm.get_parameter(Name=os.environ["DB_HOST_PARAMETER"])["Parameter"]["Value"])
    if _c["host"] not in KNOWN:
        print(json.dumps({"level": "ERROR", "message": f"cannot resolve database host {_c['host']}", "setting": os.environ["DB_HOST_PARAMETER"]}))
        raise ConnectionError(f"cannot resolve database host {_c['host']}")
    return {"claim": event.get("claim", "H-1001"), "status": "with an adjuster"}
