#!/usr/bin/env bash
# runs every minute. if the network is gone, try a bit harder each time. never reboots.
set -uo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
# shellcheck source=/dev/null
. "$here/lib/wifi.sh"
count_file=/run/oldtop-wifi-down
cards=/run/oldtop-wifi-cards

wifi_cards_save $cards
for i in $(wifi_ifaces); do iw dev "$i" set power_save off 2>/dev/null || true; done
ls /etc/oldtop/wifi/*.net >/dev/null 2>&1 || exit 0

gw=$(ip -4 route show default | awk '{ print $3; exit }')
if [ -n "$gw" ] && { ping -c 2 -W 3 "$gw" >/dev/null 2>&1 ||
     curl -fsS -m 10 -o /dev/null http://connectivity-check.ubuntu.com/ 2>/dev/null; }; then
  if [ -f $count_file ]; then echo "network is back"; rm -f $count_file; fi
  exit 0
fi

n=$(( $(cat $count_file 2>/dev/null || echo 0) + 1 ))
echo $n > $count_file
ifaces=$(wifi_ifaces)
# a card that came back late has nothing running on it yet
stopped=''
for i in $ifaces; do systemctl -q is-active "netplan-wpa-$i.service" || stopped=1; done
if [ -z "$ifaces" ] || [ $((n % 15)) = 0 ]; then
  echo "down for $n checks: restarting the wifi card"
  wifi_cards_restart $cards
  # loading its firmware can take a while. if this is not enough, the next check picks it up
  for _ in $(seq 20); do [ -n "$(wifi_ifaces)" ] && break; sleep 1; done
  # the settings did not change, but the card is new to the system
  /opt/oldtop/scripts/box/wifi-apply.sh --force
elif [ -n "$stopped" ]; then
  echo "down for $n checks: the wifi service is not running, starting it"
  /opt/oldtop/scripts/box/wifi-apply.sh --force
elif [ $((n % 5)) = 0 ]; then
  echo "down for $n checks: restarting the wifi service"
  for i in $ifaces; do systemctl restart "netplan-wpa-$i.service"; done
elif [ $((n % 5)) = 2 ]; then
  echo "down for $n checks: reconnecting"
  for i in $ifaces; do networkctl reconfigure "$i"; done
fi
exit 0
