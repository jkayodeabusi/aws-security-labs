"""HailWatch reports service (one per Region), behind the ALB, the NLB and the API's health route.
FORCE_UNHEALTHY=true makes /health fail (the stress test); SLOW_MS adds a delay (scenario H)."""
import json, os, time

REGION = os.environ.get("AWS_REGION", "?")


def handler(event, _ctx):
    path = event.get("path") or event.get("rawPath") or "/"
    slow = int(os.environ.get("SLOW_MS", "0"))
    if slow:
        time.sleep(slow / 1000)
    unhealthy = os.environ.get("FORCE_UNHEALTHY", "false") == "true"
    healthy = not unhealthy
    if path.endswith("/health"):
        code, body = (200, {"status": "ok", "region": REGION}) if healthy else (503, {"status": "unhealthy", "region": REGION})
    else:
        code, body = 200, {"service": "hailwatch-reports", "region": REGION, "path": path}
    resp = {"statusCode": code, "headers": {"Content-Type": "application/json", "X-HailWatch-Region": REGION},
            "body": json.dumps(body)}
    if "requestContext" in event and "elb" in event["requestContext"]:
        resp["statusDescription"] = f"{code} {'OK' if code == 200 else 'Service Unavailable'}"
        resp["isBase64Encoded"] = False
    return resp
