#!/usr/bin/env bash
# AWS-TRK1.01 · Securing an AWS Bedrock AI Workload Without Public Internet: prove it works, and prove what it blocks.
# Run from anywhere after `terraform apply` (needs: aws CLI v2, terraform, python3).
# Works in Linux, macOS, WSL and Git Bash. Expectations follow the deployed mode (AFTER / BEFORE / BROKEN).
set -uo pipefail

HERE="$(cd "$(dirname "$0")" && pwd)"
TF_DIR="$HERE/../terraform"
PY="$(command -v python3 || command -v python)"
TMP="$(mktemp -d)"
trap 'rm -rf "$TMP"' EXIT

out() { terraform -chdir="$TF_DIR" output -raw "$1" 2>/dev/null; }
REGION="$(out region)"; FN="$(out assistant_function)"; KB="$(out knowledge_base_id)"; DS="$(out data_source_id)"
MODE="$(out mode)"; BROKER="$(out broker_client_function)"
P_KB="$(out reachability_path_to_kb_endpoint)"; P_NET="$(out reachability_path_to_internet)"

PASS=0; FAIL=0
pass() { echo "  PASS  $1"; PASS=$((PASS+1)); }
fail() { echo "  FAIL  $1"; FAIL=$((FAIL+1)); }
expect() { if [ "$2" = "$3" ]; then pass "$1 ($2)"; else fail "$1: expected $3, got $2"; fi; }
# The file path goes in as an argument, not inside the code: Git Bash rewrites /tmp paths only in arguments.
jq_py() { "$PY" -c "import json,sys; d=json.load(open(sys.argv[1])); print($2)" "$1" 2>/dev/null || echo "?"; }

invoke() {  # invoke <payload-json> <outfile>
  aws lambda invoke --region "$REGION" --function-name "$FN" --cli-read-timeout 90 \
    --cli-binary-format raw-in-base64-out --payload "$1" "$2" >/dev/null
}

echo "== AWS-TRK1.01 verify · mode: $MODE · region: $REGION"

# 1. Ingest the claim documents into the Knowledge Base (S3 -> embeddings -> S3 Vectors)
echo "-- 1. Knowledge Base sync"
ST="NOT_STARTED"
JOB="$(aws bedrock-agent start-ingestion-job --region "$REGION" --knowledge-base-id "$KB" --data-source-id "$DS" \
        --query 'ingestionJob.ingestionJobId' --output text 2>"$TMP/ingest.err")" || JOB=""
[ -z "$JOB" ] && echo "        $(tr -s '\n' ' ' <"$TMP/ingest.err" | cut -c1-400)"
for _ in $( [ -n "$JOB" ] && seq 1 60 ); do
  ST="$(aws bedrock-agent get-ingestion-job --region "$REGION" --knowledge-base-id "$KB" --data-source-id "$DS" \
        --ingestion-job-id "$JOB" --query 'ingestionJob.status' --output text)"
  [ "$ST" = "COMPLETE" ] || [ "$ST" = "FAILED" ] && break
  sleep 5
done
expect "ingestion job $JOB" "$ST" "COMPLETE"

# 2. DNS: inside the VPC, the Bedrock name must resolve to PRIVATE endpoint addresses
echo "-- 2. Private DNS"
invoke '{"action":"dns"}' "$TMP/dns.json"
PRIV="$(jq_py "$TMP/dns.json" "d['bedrock-agent-runtime.$REGION.amazonaws.com'].get('private')")"
if [ "$MODE" = "AFTER (private access)" ]; then expect "bedrock-agent-runtime resolves privately" "$PRIV" "True"
else echo "  INFO  bedrock-agent-runtime private: $PRIV (mode $MODE)"; fi

# 3. Egress: the internet must be unreachable (except in the BEFORE design)
echo "-- 3. Internet egress"
invoke '{"action":"egress_test"}' "$TMP/egress.json"
NET="$(jq_py "$TMP/egress.json" "d['internet']")"
if [ "$MODE" = "BEFORE (legacy NAT design)" ] && [ "$NET" != "REACHABLE" ]; then
  sleep 20; invoke '{"action":"egress_test"}' "$TMP/egress.json"   # a new NAT gateway can take a moment to pass traffic
  NET="$(jq_py "$TMP/egress.json" "d['internet']")"
fi
if [ "$MODE" = "BEFORE (legacy NAT design)" ]; then expect "legacy design reaches the internet" "$NET" "REACHABLE"
else expect "internet from the app tier" "$NET" "BLOCKED"; fi

# 4. S3 through the gateway endpoint
echo "-- 4. S3 gateway endpoint"
invoke '{"action":"list_claims"}' "$TMP/list.json"
N="$(jq_py "$TMP/list.json" "len(d.get('documents', []))")"
if [ "${N:-0}" -ge 4 ]; then pass "claim documents listed through the gateway endpoint ($N)"; else fail "list_claims: $(cat "$TMP/list.json")"; fi

# 5. Ask the private assistant
echo "-- 5. Ask the assistant"
invoke '{"action":"ask","question":"What do we need before paying a hail claim over 25,000 dollars?"}' "$TMP/ask.json"
if [ "$MODE" = "BROKEN (agent endpoint removed)" ]; then
  ERR="$(jq_py "$TMP/ask.json" "d.get('error') or d.get('errorType') or 'none'")"
  case "$ERR" in
    ConnectTimeoutError|EndpointConnectionError|ConnectionClosedError|Sandbox.Timedout)
      pass "with no agent endpoint the assistant has no path ($ERR)" ;;
    none) fail "assistant still answered: look for another path out!" ;;
    *) fail "the request still reached Bedrock ($ERR), so the endpoint or another path is still there" ;;
  esac
else
  SRC="$(jq_py "$TMP/ask.json" "len(d.get('sources', []))")"
  if [ "${SRC:-0}" -ge 1 ]; then
    pass "answer with $SRC cited document(s)"
    "$PY" -c "import json,sys; d=json.load(open(sys.argv[1])); print('        ' + d['answer'][:400].replace('\n',' ') + ' ...'); [print('        source:', s) for s in d['sources']]" "$TMP/ask.json"
  else fail "ask: $(cat "$TMP/ask.json")"; fi
fi

# 6. Reachability Analyzer: fresh analyses (billed per analysis)
echo "-- 6. Reachability Analyzer"
analyse() {  # analyse <path-id> -> prints NetworkPathFound and first explanation code
  local id
  id="$(aws ec2 start-network-insights-analysis --region "$REGION" --network-insights-path-id "$1" \
        --query 'NetworkInsightsAnalysis.NetworkInsightsAnalysisId' --output text)"
  for _ in $(seq 1 40); do
    s="$(aws ec2 describe-network-insights-analyses --region "$REGION" --network-insights-analysis-ids "$id" \
          --query 'NetworkInsightsAnalyses[0].Status' --output text)"
    [ "$s" != "running" ] && break; sleep 3
  done
  aws ec2 describe-network-insights-analyses --region "$REGION" --network-insights-analysis-ids "$id" \
    --query 'NetworkInsightsAnalyses[0].[NetworkPathFound, Explanations[0].ExplanationCode]' --output text
  # Delete it once read: a path that still has analyses can't be deleted, which would block terraform destroy.
  aws ec2 delete-network-insights-analysis --region "$REGION" --network-insights-analysis-id "$id" >/dev/null 2>&1
}
if [ -n "$P_KB" ]; then
  R="$(analyse "$P_KB" | awk '{print $1}')"; expect "app tier -> Bedrock endpoint path found" "$R" "True"
fi
read -r FOUND WHY <<<"$(analyse "$P_NET")"
if [ "$MODE" = "BEFORE (legacy NAT design)" ]; then expect "legacy: app tier -> internet path found" "$FOUND" "True"
else expect "app tier -> internet path found" "$FOUND" "False"; echo "        blocked by: ${WHY:-n/a}"; fi

# 7. Optional: the broker partner reaches the assistant through PrivateLink
if [ -n "$BROKER" ]; then
  echo "-- 7. Partner PrivateLink"
  aws lambda invoke --region "$REGION" --function-name "$BROKER" --cli-read-timeout 90 --cli-binary-format raw-in-base64-out \
    --payload '{"question":"Which documents must a broker send with a hail claim?"}' "$TMP/broker.json" >/dev/null
  OK="$(jq_py "$TMP/broker.json" "'answer' in d.get('response', {})")"
  expect "broker VPC (same CIDR) gets an answer through PrivateLink" "$OK" "True"
fi

echo "== $PASS passed, $FAIL failed"
[ "$FAIL" -eq 0 ]
