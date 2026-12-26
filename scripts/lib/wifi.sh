# shellcheck shell=bash
# wifi networks are small files: line 1 name, line 2 password (empty = open), line 3 hidden yes/no.
# used by the usb builder, the installer and the box. needs json_str from common.sh.

wifi_check() { # ssid password
  local LC_ALL=C
  [ -n "$1" ] || { echo "the wifi name is empty" >&2; return 1; }
  [ "${#1}" -le 32 ] || { echo "the wifi name is longer than 32 bytes" >&2; return 1; }
  case "$1$2" in *[[:cntrl:]]*) echo "control characters are not supported" >&2; return 1 ;; esac
  if [ -n "$2" ] && { [ "${#2}" -lt 8 ] || [ "${#2}" -gt 63 ]; }; then
    echo "a wifi password has 8 to 63 characters" >&2; return 1
  fi
}

# netplan config for every saved network, on every given wifi interface
wifi_netplan() { # dir iface...
  local dir=$1 iface f ssid psk hidden aps='' ifs=''
  shift
  for f in "$dir"/*.net; do
    [ -f "$f" ] || continue
    { IFS= read -r ssid; IFS= read -r psk; IFS= read -r hidden; } < "$f" || true
    aps="$aps${aps:+, }$(json_str "$ssid"): {"
    [ -n "$psk" ] && aps="$aps\"password\": $(json_str "$psk")"
    if [ "$hidden" = yes ]; then [ -n "$psk" ] && aps="$aps, "; aps="$aps\"hidden\": true"; fi
    aps="$aps}"
  done
  [ -n "$aps" ] || return 1
  for iface in "$@"; do
    ifs="$ifs${ifs:+, }$(json_str "$iface"): {\"dhcp4\": true, \"optional\": true, \"access-points\": {$aps}}"
  done
  [ -n "$ifs" ] || return 1
  printf '{"network": {"version": 2, "wifis": {%s}}}\n' "$ifs"
}

wifi_ifaces() {
  local w
  for w in "${SYS_NET:-/sys/class/net}"/*/wireless; do
    [ -d "$w" ] && basename "$(dirname "$w")"
  done
  return 0
}

# a card that crashed can vanish from the system, and then nothing says which driver it had.
# so remember it while it works: "device-folder driver-folder module", one line per card.
wifi_cards_save() { # file
  local i dev drv mod new=''
  for i in $(wifi_ifaces); do
    dev=$(readlink -f "${SYS_NET:-/sys/class/net}/$i/device") || continue
    drv=$(readlink -f "$dev/driver") || continue
    [ -d "$drv" ] || continue
    mod=$(basename "$(readlink -f "$drv/module" || true)")
    new="$new$dev $drv ${mod:--}
"
  done
  if [ -n "$new" ] && [ "$new" != "$(cat "$1" 2>/dev/null)
" ]; then printf '%s' "$new" > "$1"; fi
}

wifi_cards_restart() { # file
  local dev drv mod name
  [ -f "$1" ] || return 0
  while read -r dev drv mod; do
    name=$(basename "$dev")
    if [ ! -d "$dev" ] && [ -w "${PCI_RESCAN:-/sys/bus/pci/rescan}" ]; then echo 1 > "${PCI_RESCAN:-/sys/bus/pci/rescan}"; sleep "${WIFI_PAUSE:-2}"; fi
    if [ ! -d "$drv" ] && [ "$mod" != - ]; then modprobe "$mod" || true; fi
    [ -d "$dev" ] && [ -d "$drv" ] || continue
    if [ -e "$dev/driver" ]; then echo "$name" > "$drv/unbind" || true; sleep "${WIFI_PAUSE:-2}"; fi
    # loading the module may have done this already
    [ -e "$dev/driver" ] || echo "$name" > "$drv/bind" || true
  done < "$1"
}
