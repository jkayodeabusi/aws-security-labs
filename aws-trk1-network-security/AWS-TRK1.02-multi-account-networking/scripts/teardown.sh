#!/usr/bin/env bash
# AWS-TRK1.02: destroy everything, then sweep both Regions for anything tagged Episode=AWS-TRK1.02.
# Cloud WAN can take 20+ minutes to delete; Lambda's VPC network interfaces can take ~20 minutes to release.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TF_DIR="$HERE/../terraform"
out() { terraform -chdir="$TF_DIR" output -raw "$1" 2>/dev/null; }
REGION="$(out region)"; REGION="${REGION:-us-east-1}"

# Reachability analyses block deleting their path: remove any left by an interrupted verify run.
for P in "$(out reachability_path_to_quotes)" "$(out reachability_path_to_dev)"; do
  [ -z "$P" ] && continue
  for A in $(aws ec2 describe-network-insights-analyses --region "$REGION" --network-insights-path-id "$P" \
             --query 'NetworkInsightsAnalyses[].NetworkInsightsAnalysisId' --output text 2>/dev/null); do
    aws ec2 delete-network-insights-analysis --region "$REGION" --network-insights-analysis-id "$A" >/dev/null && echo "deleted analysis $A"
  done
done

# The first pass often stops on a VPC Lattice target-group detach ("unexpected state UNUSED"); a second pass finishes it.
terraform -chdir="$TF_DIR" destroy -auto-approve \
  || { echo "destroy pass 1 stopped: retrying once (Lattice detach, ENIs and Cloud WAN can be slow)"; sleep 30; terraform -chdir="$TF_DIR" destroy -auto-approve; } \
  || { echo "destroy failed: re-run this script"; exit 1; }

echo "== sweep: anything still tagged Episode=AWS-TRK1.02"
for R in "$REGION" us-west-2 eu-west-1; do
  LEFT="$(aws resourcegroupstaggingapi get-resources --region "$R" --tag-filters Key=Episode,Values=AWS-TRK1.02 \
          --query 'ResourceTagMappingList[].ResourceARN' --output text 2>/dev/null)"
  echo "  $R: ${LEFT:-nothing left}"
done
echo "  (the tagging API can lag a few minutes behind deletes; re-run the sweep if something just finished deleting)"
