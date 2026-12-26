#!/usr/bin/env bash
# saves another wifi network. the old ones stay, and the box joins whichever it can see.
# asks at the terminal, or reads three lines from stdin: name, password, hidden yes/no
set -euo pipefail
S=/opt/oldtop/scripts
# shellcheck source=/dev/null
. $S/lib/common.sh
# shellcheck source=/dev/null
. $S/lib/wifi.sh
if [ -t 0 ]; then
  ssid=$(ask "wifi name: ")
  psk=$(ask_secret "password (enter if it has none): ")
  hidden=$(ask "is it hidden? yes/no [no]: ")
else
  IFS= read -r ssid; IFS= read -r psk || true; IFS= read -r hidden || true
fi
[ "$hidden" = yes ] || hidden=no
wifi_check "$ssid" "$psk" || exit 1
umask 077
mkdir -p /etc/oldtop/wifi
file=''; n=0
for f in /etc/oldtop/wifi/*.net; do
  [ -f "$f" ] || continue
  i=$(basename "$f" .net); if [ "$i" -gt "$n" ]; then n=$i; fi
  if [ "$(head -n 1 "$f")" = "$ssid" ]; then file=$f; fi
done
[ -n "$file" ] || file=/etc/oldtop/wifi/$((n + 1)).net
printf '%s\n%s\n%s\n' "$ssid" "$psk" "$hidden" > "$file"
say "saved. the connection may drop for a few seconds now."
# keep going if this very ssh connection drops
systemd-run --quiet --collect --on-active=1 $S/box/wifi-apply.sh
