"""A repair receipt lands in receipts/in/. Total it and write the result to receipts/out/."""
import json
from decimal import Decimal, InvalidOperation
from urllib.parse import unquote_plus


def total(text):
    lines, amount = 0, Decimal(0)
    for row in text.splitlines():
        try:
            amount += Decimal(row.rsplit(",", 1)[1].strip())
            lines += 1
        except (IndexError, InvalidOperation):
            continue  # a header or an empty line
    return {"lines": lines, "total_usd": str(amount)}


def handler(event, context):
    import boto3
    s3 = boto3.client("s3")
    for r in event["Records"]:
        bucket, key = r["s3"]["bucket"]["name"], unquote_plus(r["s3"]["object"]["key"])
        result = dict(total(s3.get_object(Bucket=bucket, Key=key)["Body"].read().decode()), receipt=key)
        s3.put_object(Bucket=bucket, Key=key.replace("receipts/in/", "receipts/out/") + ".json", Body=json.dumps(result))
        print(json.dumps(result))
