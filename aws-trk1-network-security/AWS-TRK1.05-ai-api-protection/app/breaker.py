"""ObttivityAI spend circuit breaker: when the spend alarm fires (via SNS), cut the API's usage-plan throttle
to a floor, never to zero, so paying customers keep a lane while the bots are dealt with.
(Cutting Lambda reserved concurrency is the other lever, but it needs spare account concurrency.)
Reset: aws apigateway update-usage-plan --usage-plan-id <id> --patch-operations
       op=replace,path=/throttle/rateLimit,value=50 op=replace,path=/throttle/burstLimit,value=100"""
import json, os
import boto3

apigw = boto3.client("apigateway")


def handler(event, _ctx):
    floor = os.environ.get("FLOOR_RPS", "1")
    plan = os.environ["USAGE_PLAN_ID"]
    alarm = json.loads(event["Records"][0]["Sns"]["Message"]) if event.get("Records") else {}
    if alarm.get("NewStateValue", "ALARM") != "ALARM":
        return {"action": "none", "state": alarm.get("NewStateValue")}
    p = apigw.update_usage_plan(usagePlanId=plan, patchOperations=[
        {"op": "replace", "path": "/throttle/rateLimit", "value": floor},
        {"op": "replace", "path": "/throttle/burstLimit", "value": str(int(float(floor)) * 2)}])
    out = {"action": "API throttle cut", "usage_plan": plan, "throttle": p.get("throttle"),
           "alarm": alarm.get("AlarmName"), "reason": alarm.get("NewStateReason")}
    print(json.dumps(out))
    return out
