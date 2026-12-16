#!/bin/bash
set -euo pipefail

TS_DIR=/opt/teamspeak3
CREDS_DIR=/root/TeamSpeak_creds
CREDS="$CREDS_DIR/credentials.txt"
FIRST_LOG="$CREDS_DIR/first_start.log"
if [ -f "$CREDS" ]; then
  exit 0
fi
install -d -m 0700 "$CREDS_DIR"

systemctl stop teamspeak3 2>/dev/null || true
rm -rf "$TS_DIR"/ts3server.sqlitedb* "$TS_DIR/logs" "$TS_DIR/files"

cd "$TS_DIR"
runuser -u teamspeak -- env LD_LIBRARY_PATH="$TS_DIR" "$TS_DIR/ts3server" license_accepted=1 >"$FIRST_LOG" 2>&1 &

for _ in $(seq 1 60); do
  grep -rqs 'token=' "$FIRST_LOG" "$TS_DIR/logs" && break
  sleep 2
done
sleep 2

pkill -TERM -u teamspeak -x ts3server || true
for _ in $(seq 1 30); do
  pgrep -u teamspeak -x ts3server >/dev/null || break
  sleep 1
done

cat "$TS_DIR"/logs/*.log >> "$FIRST_LOG" 2>/dev/null || true
chmod 600 "$FIRST_LOG"

QUERY_LOGIN="$(grep -oE 'loginname= *"[^"]+"' "$FIRST_LOG" | tail -n 1 | cut -d'"' -f2 || true)"
QUERY_PASS="$(grep -oE 'password= *"[^"]+"'   "$FIRST_LOG" | tail -n 1 | cut -d'"' -f2 || true)"
API_KEY="$(grep -oE 'apikey= *"[^"]+"'        "$FIRST_LOG" | tail -n 1 | cut -d'"' -f2 || true)"
TOKEN="$(grep -oE 'token=[A-Za-z0-9+/=]+'     "$FIRST_LOG" | tail -n 1 | cut -d= -f2- || true)"
if [ -z "$QUERY_PASS" ] || [ -z "$TOKEN" ]; then
  echo "Cannot parse TeamSpeak credentials from $FIRST_LOG"
  exit 1
fi

chown -R teamspeak:teamspeak "$TS_DIR"
systemctl enable --now teamspeak3

IMDS_TOKEN="$(curl -sf -m 5 -X PUT http://169.254.169.254/latest/api/token -H 'X-aws-ec2-metadata-token-ttl-seconds: 60' || true)"
PUBLIC_IP="$(curl -sf -m 5 -H "X-aws-ec2-metadata-token: $IMDS_TOKEN" http://169.254.169.254/latest/meta-data/public-ipv4 || true)"
[[ "$PUBLIC_IP" =~ ^[0-9]+(\.[0-9]+){3}$ ]] || PUBLIC_IP=""

umask 077
cat > "$CREDS" <<CREDS_FILE
SERVER_ADDRESS=${PUBLIC_IP:-<public-ip>}:9987
VOICE_PORT=9987/udp
FILETRANSFER_PORT=30033/tcp
QUERY_PORT=10011/tcp
SERVERADMIN_LOGIN=${QUERY_LOGIN:-serveradmin}
SERVERADMIN_PASSWORD=${QUERY_PASS}
API_KEY=${API_KEY}
PRIVILEGE_KEY=${TOKEN}
CREDS_FILE
chmod 600 "$CREDS"
ls -la "$CREDS_DIR"
