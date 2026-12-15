#!/usr/bin/env bash
# AWS-TRK1.04: destroy everything, then sweep both Regions for anything tagged Episode=AWS-TRK1.04.
# CloudFront takes ~5-15 minutes to disable and delete. The DNSSEC KMS key goes into a 7-day pending deletion
# (no charge while pending). The hosted zone is free if deleted within 12 hours of creation.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TF_DIR="$HERE/../terraform"
terraform -chdir="$TF_DIR" destroy -auto-approve \
  || { echo "destroy pass 1 stopped: retrying once"; sleep 60; terraform -chdir="$TF_DIR" destroy -auto-approve; } \
  || { echo "destroy failed: re-run this script"; exit 1; }
echo "== sweep: anything still tagged Episode=AWS-TRK1.04"
for R in us-east-1 us-west-2; do
  LEFT="$(aws resourcegroupstaggingapi get-resources --region "$R" --tag-filters Key=Episode,Values=AWS-TRK1.04 \
          --query 'ResourceTagMappingList[].ResourceARN' --output text 2>/dev/null)"
  echo "  $R: ${LEFT:-nothing left}"
done
echo "  (a KMS key 'PendingDeletion' is expected and free; the tagging API can lag a few minutes behind deletes)"
