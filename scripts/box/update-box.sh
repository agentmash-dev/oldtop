#!/usr/bin/env bash
# the box's side of scripts/update.sh. runs as root, from the fresh copy.
set -euo pipefail
new=$(cd "$(dirname "$0")/.." && pwd)
[ "$(id -u)" = 0 ] && [ -f /etc/oldtop/box.conf ] || { echo "error: run scripts/update.sh on your computer" >&2; exit 1; }
[ "$new" != /opt/oldtop/scripts ] || { echo "error: this is the installed copy" >&2; exit 1; }
echo "@updating"
find "$new" -name '._*' -delete
# new files instead of changed ones, because some of the old ones are running. your own agent files stay
cp -R --remove-destination --no-preserve=ownership "$new/." /opt/oldtop/scripts/
chown -R 0:0 /opt/oldtop/scripts
chmod -R u=rwX,go=rX /opt/oldtop/scripts
chmod 755 /opt/oldtop/scripts/*.sh /opt/oldtop/scripts/box/*.sh /opt/oldtop/scripts/box/oldtop
# writes the settings again where they changed. agents keep running
/opt/oldtop/scripts/box/oldtop setup </dev/null
echo "@updated"
