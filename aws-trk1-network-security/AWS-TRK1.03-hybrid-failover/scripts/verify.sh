#!/usr/bin/env bash
# AWS-TRK1.03 · AWS Hybrid Connectivity with Failover: answer the Head of Claims Operations with real output.
#   scripts/verify.sh       exhibits A-G (A, F, G only when their gates are on)
# Needs: terraform, python3 with boto3, AWS credentials. Works in Linux, macOS, WSL and Git Bash.
# The router takes ~5 minutes after apply to install its packages and bring both tunnels up.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PY="${PY:-$(command -v python3 || command -v python)}"
exec "$PY" "$HERE/lab.py" verify
