"""Retrieval: find the policy clauses that match the question. The lab's fault is one parameter: extra seconds per search."""
import json, os, time
import boto3
ddb, ssm = boto3.resource("dynamodb").Table(os.environ["TABLE"]), boto3.client("ssm")
STOP = {"is", "the", "to", "and", "what", "a", "of", "on", "for", "does", "how", "much", "it", "in", "my"}


def handler(event, context):
    t0 = time.time()
    delay = float(ssm.get_parameter(Name=os.environ["FAULT"])["Parameter"]["Value"])
    if delay:
        time.sleep(delay)  # stands in for an index that is being rebuilt
    waited = time.time()
    words = {w.strip("?.,").lower() for w in event["question"].split()} - STOP
    rows = ddb.query(KeyConditionExpression="pk = :p", ExpressionAttributeValues={":p": "clause"})["Items"]
    best = sorted(rows, key=lambda r: -len(words & set(r["text"].lower().replace(".", "").replace(",", "").split())))[:3]
    print(json.dumps({"event": "retrieval", "index_wait_ms": round((waited - t0) * 1000), "search_ms": round((time.time() - waited) * 1000), "clauses": len(best)}))
    return {"clauses": [r["text"] for r in best]}
