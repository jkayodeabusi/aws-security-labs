"""Asks the real question every two minutes, from outside. Fails when the answer is wrong or slow."""
import json, os, time, urllib.request
from aws_synthetics.common import synthetics_logger as log


def handler(event, context):
    body = json.dumps({"policy": "HM-1001", "question": "Is hail damage to the car covered, and what is the deductible?"}).encode()
    t0 = time.time()
    r = json.loads(urllib.request.urlopen(urllib.request.Request(os.environ["URL"] + "/ask", body, {"Content-Type": "application/json"}), timeout=28).read())
    took = time.time() - t0
    log.info(f"{took:.1f} s: {r['answer']}")
    if "500" not in r["answer"]:
        raise Exception(f"wrong answer: {r['answer'][:120]}")
    if took > float(os.environ["LIMIT"]):
        raise Exception(f"too slow: {took:.1f} s, the promise is {os.environ['LIMIT']} s")
    return "ok"
