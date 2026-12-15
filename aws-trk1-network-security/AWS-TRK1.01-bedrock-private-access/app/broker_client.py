"""Broker partner client (AWS-TRK1.01 partner PrivateLink option).

Lives in a different VPC (same CIDR as Halcyon's, on purpose) and reaches the claims assistant
only through an interface endpoint to Halcyon's endpoint service. No peering, no internet.
Invoke with {"question": "..."}.
"""
import json
import os
import urllib.parse
import urllib.request

ENDPOINT_DNS = os.environ["ENDPOINT_DNS"]


def handler(event, context):
    question = (event or {}).get("question", "Which documents must a broker send with a hail claim?")
    url = f"http://{ENDPOINT_DNS}/ask?q={urllib.parse.quote_plus(question)}"
    try:
        with urllib.request.urlopen(url, timeout=65) as r:
            return {"via": ENDPOINT_DNS, "status": r.status, "response": json.loads(r.read())}
    except Exception as exc:
        return {"via": ENDPOINT_DNS, "error": type(exc).__name__, "detail": str(exc)[:300]}
