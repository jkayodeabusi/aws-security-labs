#!/bin/bash
set -e
cat > /etc/systemd/system/claims-api.service <<'UNIT'
[Unit]
Description=Halcyon claims-status API
After=network.target

[Service]
WorkingDirectory=/opt/claims-api
ExecStart=/usr/bin/python3 -m claims_api.server
Restart=on-failure
DynamicUser=yes

[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload
systemctl enable claims-api
