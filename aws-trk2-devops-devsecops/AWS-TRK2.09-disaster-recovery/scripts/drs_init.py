"""Switches Elastic Disaster Recovery on in one Region. Terraform calls this. The roles must exist first."""
import sys, time
import boto3

d = boto3.client("drs", region_name=sys.argv[1])
for n in range(8):
    try:
        d.initialize_service(); print("ready"); break
    except Exception as e:
        print(e); time.sleep(8)  # new roles need a moment
else: sys.exit(1)
