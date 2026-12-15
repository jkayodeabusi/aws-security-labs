#!/bin/bash
# GENEVE stand-in appliance (AWS-TRK1.05 option): logs the inner IPv4 source/destination of every packet the
# Gateway Load Balancer sends it, and answers the GWLB health check on port 80. It does NOT return traffic.
cat > /usr/local/bin/geneve-log.py <<'PY'
import socket, struct, json, time, threading, http.server
def health():
    http.server.HTTPServer(("0.0.0.0", 80), type("H", (http.server.BaseHTTPRequestHandler,), {
        "do_GET": lambda s: (s.send_response(200), s.end_headers(), s.wfile.write(b"ok")),
        "log_message": lambda *a: None})).serve_forever()
threading.Thread(target=health, daemon=True).start()
s = socket.socket(socket.AF_INET, socket.SOCK_DGRAM); s.bind(("0.0.0.0", 6081))
log = open("/var/log/geneve.log", "a", buffering=1)
while True:
    data, (src, _) = s.recvfrom(9001)
    optlen = (data[0] & 0x3F) * 4          # GENEVE header: 8 bytes + options
    inner = data[8 + optlen:]
    if len(inner) >= 20 and inner[0] >> 4 == 4:
        proto = inner[9]; isrc = socket.inet_ntoa(inner[12:16]); idst = socket.inet_ntoa(inner[16:20])
        log.write(json.dumps({"t": time.strftime("%Y-%m-%dT%H:%M:%SZ", time.gmtime()), "from_gwlb": src,
                              "inner_src": isrc, "inner_dst": idst, "proto": proto, "bytes": len(data)}) + "\n")
PY
cat > /etc/systemd/system/geneve-log.service <<'UNIT'
[Unit]
Description=GENEVE stand-in appliance
After=network-online.target
[Service]
ExecStart=/usr/bin/python3 /usr/local/bin/geneve-log.py
Restart=always
[Install]
WantedBy=multi-user.target
UNIT
systemctl daemon-reload && systemctl enable --now geneve-log.service
