#!/usr/bin/env bash
# AWS-TRK1.03 · the 22:00 stress test: the claims reader reads the archive once a second for 150 s;
# at +20 s tunnel 1 is cut on the router (both directions dropped, like a fibre cut: no goodbye messages).
# BGP's hold timer (30 s) and dead-peer detection decide how long the gap is. Then tunnel 1 is restored,
# and the timeline (exhibit H) and the model's write-up (exhibit I) are built from the evidence.
set -uo pipefail
HERE="$(cd "$(dirname "$0")" && pwd)"
PY="${PY:-$(command -v python3 || command -v python)}"
"$PY" "$HERE/lab.py" failover || exit 1
"$PY" "$HERE/failover_timeline.py" "$@"
