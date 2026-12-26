#!/usr/bin/env bash
# writes the netplan file from /etc/oldtop/wifi and applies it. run as root.
# --force applies it even if nothing changed.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=/dev/null
. "$here/lib/common.sh"
# shellcheck source=/dev/null
. "$here/lib/wifi.sh"
out=/etc/netplan/60-oldtop-wifi.yaml
ifaces=$(wifi_ifaces)
[ -n "$ifaces" ] || { warn "no wifi card found"; exit 0; }
umask 077
new=$(mktemp)
# shellcheck disable=SC2086
wifi_netplan /etc/oldtop/wifi $ifaces > "$new"
if [ "${1:-}" != --force ] && cmp -s "$new" $out; then rm -f "$new"; exit 0; fi
old=$(mktemp); if [ -f $out ]; then cp $out "$old"; fi
install -m 600 "$new" $out
if ! netplan generate; then
  if [ -s "$old" ]; then install -m 600 "$old" $out; else rm -f $out; fi
  rm -f "$new" "$old"; die "netplan did not accept the wifi settings. the old ones are back."
fi
rm -f "$new" "$old"
netplan apply
