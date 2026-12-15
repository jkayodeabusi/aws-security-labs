#!/usr/bin/env bash
# AWS-TRK1.02 · Connecting AWS Accounts and Regions Securely: tick the CTO's sign-off sheet with real output.
#   scripts/verify.sh            run every check for the deployed mode
#   scripts/verify.sh dryrun     Cloud WAN only: create the "share shared with dev" policy version and Dry-Run it
#   scripts/verify.sh flows      Flow Monitor only: the top flows claims -> rival_quotes (exhibit H)
# Needs: aws CLI v2, terraform, python3. Works in Linux, macOS, WSL and Git Bash.
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TF_DIR="$HERE/../terraform"
PY="${PY:-$(command -v python3 || command -v python)}"   # PY=/path/to/python to use a newer boto3
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT
NM_REGION="us-west-2"   # Network Manager / Cloud WAN API home Region

out()  { terraform -chdir="$TF_DIR" output -raw "$1" 2>/dev/null; }
outj() { terraform -chdir="$TF_DIR" output -json "$1" 2>/dev/null; }
# The file path goes in as an argument, not inside the code: Git Bash rewrites /tmp paths only in arguments.
jq_py() { "$PY" -c "import json,sys; d=json.load(open(sys.argv[1])); print($2)" "$1" 2>/dev/null || echo "?"; }
key()   { echo "$1" | "$PY" -c "import json,sys; print(json.load(sys.stdin).get(sys.argv[1],''))" "$2"; }

PASS=0; FAIL=0
pass() { echo "  PASS  $1"; PASS=$((PASS+1)); }
fail() { echo "  FAIL  $1"; FAIL=$((FAIL+1)); }
expect() { if [ "$2" = "$3" ]; then pass "$1 ($2)"; else fail "$1: expected $3, got $2"; fi; }

REGION="$(out region)"; MODE="$(out mode)"; BROKEN="$(out break_blackhole)"
IPS="$(outj server_ips)"; FNS="$(outj caller_functions)"; URLS="$(outj lattice_urls)"
CN="$(out core_network_id)"; GN="$(out global_network_id)"; EDGE="$(out cloudwan_home_edge)"
FM="$(out flow_monitor_name)"

# The Dry Run and Flow Monitor APIs need a recent boto3 (the AWS CLI may not have them yet).
has_api() { "$PY" -c "import boto3,sys; sys.exit(0 if hasattr(boto3.client(sys.argv[1],region_name='us-east-1'),sys.argv[2]) else 1)" "$1" "$2" 2>/dev/null; }

flows() {
  echo "-- LINE 7 · See it working: Network Flow Monitor (exhibit H)"
  PROBE="$(aws ec2 describe-instances --region "$REGION" --filters Name=tag:Name,Values=halcyon-trk102-claims-probe \
           Name=instance-state-name,Values=running --query 'Reservations[0].Instances[0].InstanceId' --output text)"
  PING="$(aws ssm describe-instance-information --region "$REGION" --filters Key=InstanceIds,Values="$PROBE" \
          --query 'InstanceInformationList[0].PingStatus' --output text 2>/dev/null)"
  AS="$(aws ssm list-associations --region "$REGION" --association-filter-list key=AssociationName,value=halcyon-trk102-flow-monitor-agent \
        --query 'Associations[0].Overview.Status' --output text 2>/dev/null)"
  echo "  INFO  probe in Systems Manager: ${PING:-not registered} · agent install: ${AS:-none}"
  [ "$PING" != "Online" ] && echo "        (the probe registers once the NAT route exists; if it stays offline for 10 minutes, reboot it)"
  if has_api networkflowmonitor start_query_monitor_top_contributors; then "$PY" "$HERE/flowmonitor.py" "$FM" "$REGION" 60
  else echo "  Needs boto3 with the Network Flow Monitor API: pip install --upgrade boto3"; fi
}
if [ "${1:-}" = "flows" ]; then
  [ -z "$FM" ] && { echo "Flow Monitor is off (enable_flow_monitor = false)."; exit 1; }
  flows; exit 0
fi

invoke() {  # invoke <caller: claims_app|agent|developer> <payload-json> <outfile>
  aws lambda invoke --region "$REGION" --function-name "$(key "$FNS" "$1")" --cli-read-timeout 60 \
    --cli-binary-format raw-in-base64-out --payload "$2" "$3" >/dev/null
}

# ---------------------------------------------------------------- dryrun subcommand
if [ "${1:-}" = "dryrun" ]; then
  [ -z "$CN" ] && { echo "Cloud WAN is off (enable_cloud_wan = false)."; exit 1; }
  echo "== LINE 3 · Change it safely: new policy version + change set + Dry Run"
  outj cloudwan_dryrun_policy | "$PY" -c "import json,sys; print(json.load(sys.stdin))" > "$TMP/policy.json"
  VER="$(aws networkmanager put-core-network-policy --region "$NM_REGION" --core-network-id "$CN" \
          --policy-document "$(cat "$TMP/policy.json")" --description "share shared with dev (dry run)" \
          --query 'CoreNetworkPolicy.PolicyVersionId' --output text)" || { echo "put-core-network-policy failed"; exit 1; }
  echo "  policy version $VER created (not executed: LIVE is unchanged)"
  for _ in $(seq 1 60); do
    ST="$(aws networkmanager get-core-network-policy --region "$NM_REGION" --core-network-id "$CN" --policy-version-id "$VER" \
          --query 'CoreNetworkPolicy.ChangeSetState' --output text)"
    [ "$ST" = "READY_TO_EXECUTE" ] || [ "$ST" = "FAILED_GENERATION" ] && break; sleep 10
  done
  echo "  change set: $ST"
  echo "-- change set (what the version would create, change or delete)"
  aws networkmanager get-core-network-change-set --region "$NM_REGION" --core-network-id "$CN" --policy-version-id "$VER" \
    --query 'CoreNetworkChanges[].[Type,Action,Identifier]' --output table
  echo "-- Dry Run (predicted routing impact)"
  # The AWS CLI may not have the Dry Run commands yet; boto3 >= 1.44 does (scripts/dryrun.py).
  if has_api networkmanager start_core_network_policy_dry_run; then
    "$PY" "$HERE/dryrun.py" "$CN" "$VER" "$EDGE"
  else
    echo "  Needs boto3 with the Dry Run API: pip install --upgrade boto3 (then: python scripts/dryrun.py $CN $VER $EDGE)."
    echo "  Or in the console: Network Manager > Core network > Policy versions > version $VER > Dry Run."
  fi
  echo "  To apply the change for real: set cloudwan_share_shared_with_dev = true and run terraform apply."
  exit 0
fi

echo "== AWS-TRK1.02 verify · mode: $MODE · region: $REGION"

# ---------------------------------------------------------------- LINE 1 + 2 (Transit Gateway)
echo "-- LINE 1 · One backbone (Transit Gateway): claims -> rival quotes over IP"
invoke claims_app "{\"action\":\"tcp\",\"host\":\"$(key "$IPS" rival_quotes)\",\"port\":8080}" "$TMP/q.json"
Q="$(jq_py "$TMP/q.json" "d['result']")"
if [ "$BROKEN" = "true" ]; then expect "claims -> rival quotes is dropped by the blackhole route" "$Q" "NO_CONNECTION"
else expect "claims -> rival quotes through the Transit Gateway" "$Q" "CONNECTED"; fi

echo "-- LINE 2 · Dev never reaches prod: claims -> dev (same security-group allowance, different segment)"
invoke claims_app "{\"action\":\"tcp\",\"host\":\"$(key "$IPS" dev)\",\"port\":8080}" "$TMP/d.json"
expect "claims -> dev is unreachable (no route in the prod route table)" "$(jq_py "$TMP/d.json" "d['result']")" "NO_CONNECTION"

echo "-- Reachability Analyzer (exhibit A, and the segment check)"
analyse() {  # analyse <label> <path-id> <expected True|False>
  local A F
  A="$(aws ec2 start-network-insights-analysis --region "$REGION" --network-insights-path-id "$2" \
        --query 'NetworkInsightsAnalysis.NetworkInsightsAnalysisId' --output text)" || { fail "$1: could not start"; return; }
  for _ in $(seq 1 30); do
    ST="$(aws ec2 describe-network-insights-analyses --region "$REGION" --network-insights-analysis-ids "$A" \
          --query 'NetworkInsightsAnalyses[0].Status' --output text)"
    [ "$ST" != "running" ] && break; sleep 5
  done
  aws ec2 describe-network-insights-analyses --region "$REGION" --network-insights-analysis-ids "$A" \
    --query 'NetworkInsightsAnalyses[0]' --output json > "$TMP/ra.json"
  F="$(jq_py "$TMP/ra.json" "d.get('NetworkPathFound')")"
  expect "$1 path found" "$F" "$3"
  [ "$F" = "False" ] && echo "        why: $(jq_py "$TMP/ra.json" "', '.join(sorted({e.get('ExplanationCode','?') for e in d.get('Explanations',[])}))")"
  aws ec2 delete-network-insights-analysis --region "$REGION" --network-insights-analysis-id "$A" >/dev/null 2>&1
}
if [ "$BROKEN" = "true" ]; then analyse "claims -> rival quotes (blackhole)" "$(out reachability_path_to_quotes)" "False"
  echo "        prod route table:"
  aws ec2 search-transit-gateway-routes --region "$REGION" --transit-gateway-route-table-id "$(out tgw_route_table_prod)" \
    --filters Name=state,Values=active,blackhole --query 'Routes[].[DestinationCidrBlock,Type,State]' --output text | sed 's/^/          /'
else analyse "claims -> rival quotes" "$(out reachability_path_to_quotes)" "True"; fi
analyse "claims -> dev" "$(out reachability_path_to_dev)" "False"

echo "-- RAM: the hub is shared (exhibit B)"
RS="$(aws ram get-resource-shares --region "$REGION" --resource-owner SELF --resource-share-arns "$(out ram_share_arn)" \
      --query 'resourceShares[0].status' --output text 2>/dev/null)"
expect "Transit Gateway resource share" "$RS" "ACTIVE"
echo "        principals: $(aws ram list-principals --region "$REGION" --resource-owner SELF --resource-share-arns "$(out ram_share_arn)" \
      --query 'principals[].id' --output text 2>/dev/null || echo none)"

# ---------------------------------------------------------------- LINE 4 (Lattice, overlapping ranges)
echo "-- LINE 4 · Overlapping ranges talk through VPC Lattice (both VPCs are 10.40.0.0/16)"
PURL="$(key "$URLS" policy)"; PHOST="$(echo "$PURL" | sed -e 's#https://##' -e 's#/$##')"
invoke claims_app "{\"action\":\"dns\",\"name\":\"$PHOST\"}" "$TMP/dns.json"
echo "  INFO  $PHOST resolves inside claims to: $(jq_py "$TMP/dns.json" "d.get('addresses', d.get('error'))")"
invoke claims_app "{\"action\":\"call\",\"url\":\"$PURL\",\"sign\":false}" "$TMP/u.json"
expect "unsigned call to the rival policy service is denied" "$(jq_py "$TMP/u.json" "d['status']")" "403"
invoke claims_app "{\"action\":\"call\",\"url\":\"$PURL\",\"sign\":true}" "$TMP/s.json"
expect "signed call from the claims app is allowed" "$(jq_py "$TMP/s.json" "d['status']")" "200"
echo "        answered by: $(jq_py "$TMP/s.json" "d.get('body','')[:120]")"

# ---------------------------------------------------------------- LINE 6 (MCP tools)
echo "-- LINE 6 · The agent's payout tool (MCP server as a Lattice service)"
TURL="$(key "$URLS" authorise-payout)"
BODY='{"jsonrpc":"2.0","id":1,"method":"tools/call","params":{"name":"authorise_payout","arguments":{"claim":"C-90311"}}}'
for who in agent developer claims_app; do
  P="$("$PY" -c "import json,sys; print(json.dumps({'action':'call','url':sys.argv[1],'sign':True,'method':'POST','body':json.loads(sys.argv[2])}))" "$TURL" "$BODY")"
  invoke "$who" "$P" "$TMP/t-$who.json"
done
expect "payout tool: the agent's role is allowed" "$(jq_py "$TMP/t-agent.json" "d['status']")" "200"
expect "payout tool: a developer's role is denied" "$(jq_py "$TMP/t-developer.json" "d['status']")" "403"
expect "payout tool: the claims app's role is denied" "$(jq_py "$TMP/t-claims_app.json" "d['status']")" "403"

# ---------------------------------------------------------------- LINE 5 (Service Connect)
LG="$(out ecs_log_group)"
if [ -n "$LG" ]; then
  echo "-- LINE 5 · Services find each other (ECS Service Connect, name quotes-api)"
  SC=""
  for _ in $(seq 1 18); do   # tasks can take a few minutes to start after apply
    # MSYS_NO_PATHCONV: stop Git Bash rewriting the /halcyon/... log-group name into a Windows path
    SC="$(MSYS_NO_PATHCONV=1 aws logs filter-log-events --region "$REGION" --log-group-name "$LG" --log-stream-name-prefix caller \
          --filter-pattern '"quotes-api 200"' --start-time $(( ($(date +%s) - 600) * 1000 )) \
          --query 'events[-1].message' --output text 2>/dev/null | grep -v '^None$' | tail -1)"
    [ -n "$SC" ] && [ "$SC" != "None" ] && break; sleep 10
  done
  if [ -n "$SC" ] && [ "$SC" != "None" ]; then pass "caller reached quotes-api by name: $(echo "$SC" | cut -c1-100)"
  else fail "no 'quotes-api 200' line in $LG yet (check the ECS services are RUNNING)"; fi
fi

# ---------------------------------------------------------------- Cloud WAN (LINE 2 global + STRESS TEST)
if [ -n "$CN" ]; then
  echo "-- LINE 2 · Cloud WAN segments (exhibit C)"
  routes() {
    aws networkmanager get-network-routes --region "$NM_REGION" --global-network-id "$GN" \
      --route-table-identifier "{\"CoreNetworkSegmentEdge\":{\"CoreNetworkId\":\"$CN\",\"SegmentName\":\"$1\",\"EdgeLocation\":\"$EDGE\"}}" \
      --query 'NetworkRoutes[].DestinationCidrBlock' --output text 2>/dev/null
  }
  DEV_R="$(routes dev)"; PROD_R="$(routes prod)"
  echo "  INFO  dev segment routes at $EDGE:  ${DEV_R:-none}"
  echo "  INFO  prod segment routes at $EDGE: ${PROD_R:-none}"
  if echo "$DEV_R" | grep -Eq '10\.40\.|10\.47\.'; then fail "dev segment has a route to a prod range"
  else pass "dev segment has no route to any prod range"; fi
  MA="$(out mistag_attachment_id)"
  if [ -n "$MA" ]; then
    echo "-- STRESS TEST · the dev VPC tagged segment=prod (exhibit I)"
    S="$(aws networkmanager get-vpc-attachment --region "$NM_REGION" --attachment-id "$MA" --query 'VpcAttachment.Attachment.State' --output text)"
    expect "mis-tagged attachment waits for acceptance" "$S" "PENDING_ATTACHMENT_ACCEPTANCE"
    if echo "$(routes prod)" | grep -q '10\.45\.'; then fail "prod learned the mis-tagged VPC's range"
    else pass "prod's routes do not include the mis-tagged dev VPC (10.45.0.0/16)"; fi
  fi
fi

# ---------------------------------------------------------------- Flow Monitor (LINE 7, information only)
[ -n "$FM" ] && flows

echo
echo "== $PASS passed, $FAIL failed · mode: $MODE"
[ "$FAIL" -eq 0 ]
