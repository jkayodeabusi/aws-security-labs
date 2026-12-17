#!/bin/bash
# The deployment only succeeds if the new version answers its health check.
for i in $(seq 1 20); do
  if curl -fsS http://127.0.0.1:8080/health >/dev/null; then
    echo "healthy: $(curl -fsS http://127.0.0.1:8080/version)"
    exit 0
  fi
  sleep 2
done
echo "claims-api did not become healthy" >&2
exit 1
