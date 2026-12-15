#!/usr/bin/env bash
# AWS-TRK1.05 · Protecting an AWS AI API from Bot Abuse and Data Exfiltration: the CFO's two doors, with real output.
#   scripts/verify.sh            door1, campaigns, door2, naa (and gwlb when the option is on)
#   scripts/verify.sh door1      one step: door1 | campaigns | door2 | naa | gwlb
#   python scripts/nsm.py run    Network Security Manager: the AI-written rule and a central WAF policy (exhibit J; billable while it exists)
# Needs terraform and Python 3 with boto3 (PY=/path/to/python to pick one). Linux, macOS, WSL or Git Bash.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PY="${PY:-$(command -v python3 || command -v python)}"
if [ -n "${1:-}" ]; then exec "$PY" "$HERE/lab.py" "$1"; fi
RC=0
for STEP in door1 campaigns door2 naa; do echo; echo "######## $STEP"; "$PY" "$HERE/lab.py" "$STEP" || RC=1; done
[ -n "$(terraform -chdir="$HERE/../terraform" output -raw appliance_instance_id 2>/dev/null)" ] && { "$PY" "$HERE/lab.py" gwlb || RC=1; }
exit $RC
