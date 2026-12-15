#!/usr/bin/env bash
# AWS-TRK1.05: remove Network Security Manager resources (if any), destroy everything, then sweep.
# CloudFront takes ~5-15 minutes to disable and delete; Network Firewall ~5-10 minutes.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TF_DIR="$HERE/../terraform"
PY="${PY:-$(command -v python3 || command -v python)}"
"$PY" "$HERE/nsm.py" delete || echo "  (nsm.py delete reported a problem: check the Network Security Manager console)"
terraform -chdir="$TF_DIR" destroy -auto-approve \
  || { echo "destroy pass 1 stopped: retrying once"; sleep 60; terraform -chdir="$TF_DIR" destroy -auto-approve; } \
  || { echo "destroy failed: re-run this script"; exit 1; }
echo "== sweep: anything still tagged Episode=AWS-TRK1.05"
LEFT="$(aws resourcegroupstaggingapi get-resources --region us-east-1 --tag-filters Key=Episode,Values=AWS-TRK1.05 \
        --query 'ResourceTagMappingList[].ResourceARN' --output text 2>/dev/null)"
echo "  ${LEFT:-nothing left}"
echo "== Shield Advanced subscription (must be none):"
aws shield get-subscription-state --query SubscriptionState --output text 2>/dev/null
