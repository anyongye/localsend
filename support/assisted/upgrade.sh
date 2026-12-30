#!/bin/sh
# Upgrade only the directory. The proxy, credentials and firewall stay unchanged.
set -eu
test "$(id -u)" = 0
cd /opt/localsend-discovery
test -f discovery.py
test -f /etc/localsend-discovery/room
test -f "$1"
candidate=$(mktemp ./discovery.XXXXXX)
trap 'rm -f "$candidate"' EXIT
install -m 644 "$1" "$candidate"
PYTHONPATH=$PWD/python python3 -B -c 'import runpy,sys; runpy.run_path(sys.argv[1])' "$candidate"
backup=$(mktemp ./previous.XXXXXX)
cp -p discovery.py "$backup"
mv "$candidate" discovery.py
if systemctl restart ls-pair && sleep 2 && curl -fsS --max-time 4 http://127.0.0.1:8787/health; then
    systemctl is-active ls-pair ls-pair-https match-calendar
    echo "Updated. Previous directory saved in $PWD/$backup"
else
    cp -p "$backup" discovery.py
    systemctl restart ls-pair
    echo 'Health check failed, previous directory restored.' >&2
    exit 1
fi
