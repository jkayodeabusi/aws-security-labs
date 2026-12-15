"""HailWatch photo triage: S3 upload -> Rekognition labels -> triage/<photo>.json.
General labels describe the photo; they can't grade hail severity. Severity needs Custom Labels trained on
labelled hail photos, and anything uncertain or expensive goes to an adjuster."""
import json, urllib.parse
import boto3

rek, s3 = boto3.client("rekognition"), boto3.client("s3")
DAMAGE_HINTS = {"Roof", "Shingle", "Car", "Vehicle", "Dent", "Hail", "Ice", "Damage", "Building", "House"}


def handler(event, _ctx):
    out = []
    for rec in event["Records"]:
        bucket = rec["s3"]["bucket"]["name"]
        key = urllib.parse.unquote_plus(rec["s3"]["object"]["key"])
        labels = rek.detect_labels(Image={"S3Object": {"Bucket": bucket, "Name": key}}, MaxLabels=10, MinConfidence=60)["Labels"]
        found = [{"name": l["Name"], "confidence": round(l["Confidence"], 1)} for l in labels]
        hints = [l["name"] for l in found if l["name"] in DAMAGE_HINTS]
        top = max((l["confidence"] for l in found), default=0)
        result = {
            "photo": key,
            "labels": found,
            "photo_type": "roof or vehicle" if hints else "unknown",
            "suspected_damage": "possible" if hints else "not detected by general labels",
            "preliminary_severity": "not assessed (needs Custom Labels trained on hail photos)",
            "confidence": top,
            "recommended_action": "send to an adjuster" if top < 90 or not hints else "queue for standard review",
        }
        rkey = "triage/" + key.split("/", 1)[-1] + ".json"
        s3.put_object(Bucket=bucket, Key=rkey, Body=json.dumps(result, indent=2).encode(), ContentType="application/json")
        out.append(rkey)
    return {"written": out}
