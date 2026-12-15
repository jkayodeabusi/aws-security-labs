#!/usr/bin/env bash
# AWS-TRK1.03: destroy everything, then sweep for anything still tagged Episode=AWS-TRK1.03.
# Lambda's VPC network interfaces can take ~20 minutes to release; the Direct Connect gateway association
# (if enabled) takes 10-20 minutes to delete. Both are normal.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
TF_DIR="$HERE/../terraform"
REGION="$(terraform -chdir="$TF_DIR" output -raw region 2>/dev/null)"; REGION="${REGION:-us-east-1}"

terraform -chdir="$TF_DIR" destroy -auto-approve \
  || { echo "destroy pass 1 stopped: retrying once (Lambda ENIs and DX associations can be slow)"; sleep 60; terraform -chdir="$TF_DIR" destroy -auto-approve; } \
  || { echo "destroy failed: re-run this script"; exit 1; }

echo "== sweep: anything still tagged Episode=AWS-TRK1.03 in $REGION"
LEFT="$(aws resourcegroupstaggingapi get-resources --region "$REGION" --tag-filters Key=Episode,Values=AWS-TRK1.03 \
        --query 'ResourceTagMappingList[].ResourceARN' --output text 2>/dev/null)"
echo "  ${LEFT:-nothing left}"
echo "== untagged leftovers to check: VPN connections, Resolver endpoints, Profiles, DX gateways named halcyon-trk103"
aws ec2 describe-vpn-connections --region "$REGION" --filters Name=state,Values=available,pending \
  --query 'VpnConnections[?Tags[?Key==`Episode` && Value==`AWS-TRK1.03`]].VpnConnectionId' --output text
aws route53resolver list-resolver-endpoints --region "$REGION" --query 'ResolverEndpoints[?starts_with(Name,`halcyon-trk103`)].Id' --output text
aws directconnect describe-direct-connect-gateways --region "$REGION" --query 'directConnectGateways[?directConnectGatewayName==`halcyon-trk103-dxgw`].directConnectGatewayId' --output text
echo "  (empty lines above = nothing left; the tagging API can lag a few minutes behind deletes)"
