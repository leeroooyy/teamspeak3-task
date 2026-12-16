#!/bin/bash
set -euo pipefail

WORK=/tmp/teamspeak-build
TS_DIR=/opt/teamspeak3
API_URL="https://www.teamspeak.com/versions/server.json"
mkdir -p "$WORK"

curl -fsSL --retry 5 "$API_URL" -o "$WORK/server.json"
TS_VERSION="$(jq -r '.linux.x86_64.version'  "$WORK/server.json")"
TS_SHA256="$(jq -r  '.linux.x86_64.checksum' "$WORK/server.json")"
TS_URL="$(jq -r     '.linux.x86_64.mirrors | to_entries | first | .value' "$WORK/server.json")"
if [ -z "$TS_URL" ] || [ "$TS_URL" = "null" ]; then
  echo "TeamSpeak server for Linux x86_64 not found in $API_URL"
  exit 1
fi
echo "TeamSpeak $TS_VERSION: $TS_URL"

curl -fsSL --retry 5 "$TS_URL" -o "$WORK/teamspeak.tar.bz2"
echo "$TS_SHA256  $WORK/teamspeak.tar.bz2" | sha256sum -c -

if ! id teamspeak >/dev/null 2>&1; then
  NOLOGIN="$(command -v nologin || echo /bin/false)"
  useradd --system --user-group --home-dir "$TS_DIR" --shell "$NOLOGIN" teamspeak
fi

rm -rf "$TS_DIR"
mkdir -p "$TS_DIR"
tar -xjf "$WORK/teamspeak.tar.bz2" -C "$TS_DIR" --strip-components=1

touch "$TS_DIR/.ts3server_license_accepted"
chown -R teamspeak:teamspeak "$TS_DIR"

echo "$TS_VERSION" > /etc/teamspeak3-release
echo "TS_VERSION=$TS_VERSION" > "$WORK/build.env"
ls -la "$TS_DIR"
