#!/bin/sh
set -eu
cd "$(dirname "$0")"
test "$(id -u)" = 0 || { echo "Run with sudo"; exit 1; }
dest=/opt/localsend-discovery
if [ -e "$dest" ] || [ -e /etc/localsend-discovery ] || systemctl cat ls-pair.service >/dev/null 2>&1 || systemctl cat ls-pair-https.service >/dev/null 2>&1; then
    echo 'Existing installation found, no files changed.'
    exit 1
fi
test -z "$(ss -H -ltn 'sport = :443 or sport = :8787')" || { echo "Port already used"; exit 1; }
grep -Eq '^[0-9a-f]{64}$' room
install -d -m 755 "$dest" "$dest/python"
install -d -m 700 /etc/localsend-discovery
install -m 600 room /etc/localsend-discovery/room
install -m 755 vendor/usr/bin/caddy "$dest/"
install -m 644 discovery.py Caddyfile "$dest/"
cp -R vendor/usr/lib/python3/dist-packages/websockets "$dest/python/"
chmod -R a+rX "$dest/python"
install -m 644 ls-pair.service ls-pair-https.service /etc/systemd/system/
systemctl daemon-reload
systemctl enable --now ls-pair.service ls-pair-https.service
sleep 2
systemctl is-active ls-pair ls-pair-https match-calendar
ss -ltn 'sport = :443 or sport = :8787'
