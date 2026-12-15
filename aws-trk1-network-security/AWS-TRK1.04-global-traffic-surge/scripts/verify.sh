#!/usr/bin/env bash
# AWS-TRK1.04 · Scaling an AWS AI App for a 40x Traffic Surge: the COO's shift, answered with real output.
#   scripts/verify.sh                 exhibits A, B, C, (D), E, F, G
#   scripts/verify.sh failover before|after   the stress test's snapshots (C and D)
#   scripts/verify.sh surge           60 s of load on Region A's ALB
#   scripts/verify.sh diagnose slow|partner   exhibits H and I: "is it us or the internet?"
# Needs terraform and Python 3 with boto3 (PY=/path/to/python to pick one). Linux, macOS, WSL or Git Bash.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PY="${PY:-$(command -v python3 || command -v python)}"
exec "$PY" "$HERE/lab.py" "${1:-verify}" "${@:2}"
