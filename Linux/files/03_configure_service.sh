#!/bin/bash
set -euo pipefail

cat > /etc/systemd/system/teamspeak3.service <<'UNIT'
[Unit]
Description=TeamSpeak 3 Server
After=network-online.target
Wants=network-online.target

[Service]
User=teamspeak
Group=teamspeak
WorkingDirectory=/opt/teamspeak3
Environment=LD_LIBRARY_PATH=/opt/teamspeak3
ExecStart=/opt/teamspeak3/ts3server license_accepted=1
Restart=on-failure
RestartSec=10

[Install]
WantedBy=multi-user.target
UNIT

systemctl daemon-reload
systemctl disable teamspeak3.service 2>/dev/null || true

if command -v firewall-cmd >/dev/null && systemctl is-active --quiet firewalld; then
  firewall-cmd --permanent --add-port=9987/udp --add-port=30033/tcp --add-port=10011/tcp
  firewall-cmd --reload
fi
if command -v ufw >/dev/null && [[ "$(ufw status)" == *"Status: active"* ]]; then
  ufw allow 9987/udp
  ufw allow 30033/tcp
  ufw allow 10011/tcp
fi
