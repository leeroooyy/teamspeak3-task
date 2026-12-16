#!/bin/bash
set -euo pipefail

WORK=/tmp/teamspeak-build
TS_DIR=/opt/teamspeak3
TEST_DIR="$WORK/verify"
. "$WORK/build.env"

rm -rf "$TEST_DIR"
cp -a "$TS_DIR" "$TEST_DIR"
chown -R teamspeak:teamspeak "$TEST_DIR"

cd "$TEST_DIR"
runuser -u teamspeak -- env LD_LIBRARY_PATH="$TEST_DIR" "$TEST_DIR/ts3server" license_accepted=1 >"$WORK/verify.out" 2>&1 &

READY=no
for i in $(seq 1 60); do
  if grep -rqs 'token=' "$WORK/verify.out" "$TEST_DIR/logs"; then READY=yes; break; fi
  pgrep -u teamspeak -x ts3server >/dev/null || { echo "Server process exited"; break; }
  echo "Waiting for TeamSpeak... ($i/60)"
  sleep 2
done
if [ "$READY" != yes ]; then
  tail -n 40 "$WORK/verify.out"
  echo "TeamSpeak server did not start"
  exit 1
fi
sleep 3

ss -Hlun 'sport = :9987'
ss -Hltn '( sport = :30033 or sport = :10011 )'
[ -n "$(ss -Hlun 'sport = :9987')" ]
[ -n "$(ss -Hltn 'sport = :30033')" ]
[ -n "$(ss -Hltn 'sport = :10011')" ]

cat "$TEST_DIR"/logs/*.log >> "$WORK/verify.out" 2>/dev/null || true
set +x
TEST_PASS="$(grep -oE 'password= *"[^"]+"' "$WORK/verify.out" | tail -n 1 | cut -d'"' -f2 || true)"
TEST_TOKEN="$(grep -oE 'token=[A-Za-z0-9+/=]+' "$WORK/verify.out" | tail -n 1 | cut -d= -f2- || true)"
set -x
[ -n "$TEST_PASS" ]  || { echo "serveradmin password not found in log"; exit 1; }
[ -n "$TEST_TOKEN" ] || { echo "privilege key not found in log"; exit 1; }
echo "Parsed from log: serveradmin password (${#TEST_PASS} chars), privilege key (${#TEST_TOKEN} chars)"

set +x
exec 4<>/dev/tcp/127.0.0.1/10011
Q_PASS="$(printf '%s' "$TEST_PASS" | sed -e 's/\\/\\\\/g' -e 's|/|\\/|g' -e 's/ /\\s/g' -e 's/|/\\p/g')"
printf 'login serveradmin %s\nversion\nquit\n' "$Q_PASS" >&4
timeout 10 cat <&4 | tr -d '\r' > "$WORK/query.txt" || true
exec 4<&-
set -x
cat "$WORK/query.txt"
grep -q '^version=' "$WORK/query.txt"
[ "$(grep -c 'error id=0 msg=ok' "$WORK/query.txt")" -ge 2 ]

pkill -TERM -u teamspeak -x ts3server || true
for _ in $(seq 1 30); do
  pgrep -u teamspeak -x ts3server >/dev/null || break
  sleep 1
done
cd /
rm -rf "$TEST_DIR"
ls -la "$TS_DIR"
[ ! -e "$TS_DIR/ts3server.sqlitedb" ]

echo "BUILD_SUMMARY teamspeak=$TS_VERSION"
