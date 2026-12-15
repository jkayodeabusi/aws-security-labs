"""Archive sync for AWS-TRK1.03: copies the archive's documents over the hybrid link into S3,
where a Bedrock Knowledge Base can use them. A Knowledge Base can't crawl a private data centre."""
import os, urllib.request
import boto3

URL = os.environ["ARCHIVE_URL"]
BUCKET = os.environ["BUCKET"]
s3 = boto3.client("s3")


def handler(_event, _ctx):
    with urllib.request.urlopen(f"{URL}/docs/index.txt", timeout=5) as r:
        names = [n.strip() for n in r.read().decode().splitlines() if n.strip()]
    copied = []
    for name in names:
        with urllib.request.urlopen(f"{URL}/docs/{name}", timeout=5) as r:
            body = r.read()
        key = f"archive/{name}"
        s3.put_object(Bucket=BUCKET, Key=key, Body=body, ContentType="text/markdown",
                      Metadata={"source": f"{URL}/docs/{name}"})
        copied.append({"key": key, "bytes": len(body)})
    return {"source": URL, "bucket": BUCKET, "copied": copied}
