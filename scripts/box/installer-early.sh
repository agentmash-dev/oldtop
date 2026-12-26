#!/usr/bin/env bash
# runs inside the ubuntu installer, before it looks at the network.
# the installer only loads its wifi package once it sees a wifi card, and can look for a package
# mirror before that is done. so: load it here, connect, and wait. if it fails, the install goes on offline.
set -uo pipefail
seed=/run/oldtop
# shellcheck source=/dev/null
. "$seed/oldtop/scripts/lib/common.sh"
# shellcheck source=/dev/null
. "$seed/oldtop/scripts/lib/wifi.sh"
note() { echo "oldtop: $*" | tee /dev/console 2>/dev/null; }

ls "$seed"/private/wifi/*.net >/dev/null 2>&1 || { note "no wifi given, using the cable"; exit 0; }

note "waiting for the wifi card"
ifaces=''
for _ in $(seq 30); do
  ifaces=$(wifi_ifaces); [ -n "$ifaces" ] && break
  sleep 2
done
[ -n "$ifaces" ] || { note "no wifi card found. installing without internet"; exit 0; }

if ! command -v wpa_supplicant >/dev/null; then
  note "loading wifi support. this can take two minutes"
  apt-get -o Acquire::Retries=0 install -y wpasupplicant >/tmp/oldtop-wpa.log 2>&1 ||
    dpkg -i /cdrom/pool/main/w/wpa/wpasupplicant_*.deb >>/tmp/oldtop-wpa.log 2>&1 ||
    note "could not load wifi support"
fi

umask 077
# shellcheck disable=SC2086
wifi_netplan "$seed/private/wifi" $ifaces > /etc/netplan/60-oldtop-wifi.yaml
netplan apply 2>/dev/null

note "connecting to wifi"
for _ in $(seq 60); do
  if ip -4 route show default | grep -q .; then
    note "wifi connected"
    # hand the same settings to the installer, so it does not take the wifi down again
    python3 - /autoinstall.yaml /etc/netplan/60-oldtop-wifi.yaml <<'PY' || note "could not pass the wifi settings on"
import sys, yaml
path, wifi = sys.argv[1:]
data = yaml.safe_load(open(path))
root = data.get("autoinstall", data)
net = root.setdefault("network", {"version": 2})
net = net.get("network", net)
net["wifis"] = yaml.safe_load(open(wifi))["network"]["wifis"]
yaml.safe_dump(data, open(path, "w"), allow_unicode=True)
PY
    exit 0
  fi
  sleep 2
done
note "wifi did not connect. check the name and password later. installing without internet"
