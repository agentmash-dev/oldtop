#!/usr/bin/env bash
# shellcheck disable=SC1090,SC1091,SC2016,SC2034,SC2086
# answers, wifi settings, the installer file, and the "a person has to do this" stops
. "$(dirname "$0")/lib.sh"
. "$ROOT/scripts/lib/common.sh"
for f in wifi config image; do . "$ROOT/scripts/lib/$f.sh"; done
OLDTOP_CONF=$T/oldtop.conf OLDTOP_OUT=$T
conf() { printf 'BOX_NAME=box\nBOX_USER=sam\n%s\n' "$1" > "$OLDTOP_CONF"; (load_config) 2>&1 && echo good; }

is "minimal answers" good "$(conf '')"
has "agent as user" "already used" "$(conf BOX_USER=agent)"
has "bad user" BOX_USER "$(conf 'BOX_USER=a b')"
has "bad name" BOX_NAME "$(conf 'BOX_NAME=-x')"
has "unknown agent" "no agent" "$(conf AGENTS=nope)"
has "path as agent" "no agent" "$(conf AGENTS=../x)"
is "two agents" good "$(conf 'AGENTS=claude codex')"
has "long wifi name" "32 bytes" "$(conf WIFI_SSID=123456789012345678901234567890123)"
has "quoted wifi name" "without quotes" "$(conf 'WIFI_SSID="my net"')"
is "a quote inside is fine" good "$(conf "WIFI_SSID=sam's net")"
# shellcheck disable=SC2016
printf 'BOX_NAME=$(touch %s/ran)\nBOX_USER=sam\n' "$T" > "$OLDTOP_CONF"; (load_config) >/dev/null 2>&1
is "answers are never run as code" no "$([ -e "$T/ran" ] && echo yes || echo no)"

wifi_check net short 2>/dev/null && r=ok || r=no; is "short wifi password" no $r
wifi_check net '' && r=ok || r=no; is "open network" ok $r

mkdir "$T/w"
# shellcheck disable=SC1003
printf '%s\n%s\nno\n' 'my "net": #1 \ é' 'p"a\ss: {x}#' > "$T/w/1.net"
printf 'cafe\n\nyes\n' > "$T/w/2.net"
wifi_netplan "$T/w" wlp1s0 wlan1 > "$T/np.yaml"
# shellcheck disable=SC1003
if have python3; then
  got=$(python3 -c '
import json,sys
w=json.load(open(sys.argv[1],encoding="utf-8"))["network"]["wifis"]
assert set(w)=={"wlp1s0","wlan1"}
a=w["wlp1s0"]["access-points"]
print(a["my \"net\": #1 \\ é"]["password"], a["cafe"])' "$T/np.yaml")
  is "odd characters survive" "p\"a\\ss: {x}# {'hidden': True}" "$got"
fi
is "no networks, no file" no "$(mkdir "$T/e"; wifi_netplan "$T/e" wlan0 >/dev/null && echo yes || echo no)"

if o=$(find_openssl); then
  h=$(hash_password 'pass word'); has "password hash" '$6$' "$h"
  salt=$(echo "$h" | cut -d'$' -f3)
  is "password hash matches" "$h" "$(printf 'pass word\n' | "$o" passwd -6 -salt "$salt" -stdin)"
fi

BOX_NAME=box BOX_USER=sam KEYBOARD=us TIMEZONE=Europe/Berlin
write_user_data "$T/user-data" '$6$salt$hash' 'ssh-ed25519 AAAA test'
if python3 -c 'import yaml' 2>/dev/null; then
  is "installer file" "storage offline-install False False" "$(python3 -c '
import yaml,sys
a=yaml.safe_load(open(sys.argv[1]))["autoinstall"]
print(a["interactive-sections"][0],a["apt"]["fallback"],a["ssh"]["allow-pw"],"storage" in a)' "$T/user-data")"
fi
is "the installer is never told to skip its question" "" "$(grep -rnE 'autoinstall( |$).*(cmdline|linux)' "$ROOT/scripts")"

# pasted tokens
t=sk-ant-oat01-aaaaaaaaaaaaaaaaaaaaaaaa
token_check claude $t && r=ok || r=no; is "a claude token" ok $r
token_check claude sk-ant-api03-aaaaaaaaaaaaaaaaaaaaaaaa 2>/dev/null && r=ok || r=no; is "an api key is not one" no $r
token_check codex 'sk-aaaaaaaaaaaaaaaaaaaa;id' 2>/dev/null && r=ok || r=no; is "odd characters are refused" no $r
SSH_KEY=$T/k AGENTS="claude codex" WIFI_SSID=''; echo key > "$T/k.pub"
make_seed_dir "$T/seed0" h ''; is "no token, no file" no "$([ -e "$T/seed0/private/logins" ] && echo yes || echo no)"
LOGINS="claude $t
"; make_seed_dir "$T/seed1" h ''; is "a token goes on the stick" "$t" "$(cat "$T/seed1/private/logins/"*)"
unset LOGINS

# ubuntu must leave the stick alone, or it formats the partition with the answers
if have xorriso; then
  mkdir -p "$T/iso/boot/grub" "$T/boot"
  printf 'menuentry "x" {\n    linux  /casper/vmlinuz  --- \n}\n' > "$T/iso/boot/grub/grub.cfg"
  printf '%s  ./boot/grub/grub.cfg\n%s  ./other\n' 00000000000000000000000000000000 11111111111111111111111111111111 > "$T/iso/md5sum.txt"
  xorriso -as mkisofs -quiet -r -o "$T/fake.iso" "$T/iso" 2>/dev/null
  stick_boot_files "$T/fake.iso" "$T/boot"
  has "ubuntu does not touch the stick's partitions" "/casper/vmlinuz nopersistent  ---" "$(cat "$T/boot/grub.cfg")"
  is "ubuntu's own file check still fits" "$(openssl md5 -r "$T/boot/grub.cfg" | cut -c1-32)  ./boot/grub/grub.cfg" "$(head -n 1 "$T/boot/md5sum.txt")"
  is "the other checksums stay" "11111111111111111111111111111111  ./other" "$(tail -n 1 "$T/boot/md5sum.txt")"
fi
echo 'nothing to change' > "$T/no.cfg"
is "an unknown boot menu is refused" no "$(boot_option nopersistent "$T/no.cfg" && echo yes || echo no)"

# a wifi card that vanished is brought back
S=$T/sys; mkdir -p "$S/dev/0000:02:00.0" "$S/drv/fakewifi" "$S/mod/fakewifi" "$S/net/wlan0/wireless" "$S/net/eth0"
ln -s "$S/mod/fakewifi" "$S/drv/fakewifi/module"; ln -s "$S/drv/fakewifi" "$S/dev/0000:02:00.0/driver"; ln -s "$S/dev/0000:02:00.0" "$S/net/wlan0/device"
: > "$S/rescan"
export SYS_NET=$S/net PCI_RESCAN=$S/rescan WIFI_PAUSE=0
# shellcheck disable=SC2329
modprobe() { echo "$1" > "$S/modprobe"; mkdir -p "$S/drv/$1"; }
wifi_cards_save "$T/cards"
is "wifi card is remembered" "0000:02:00.0 fakewifi" "$(awk '{ n=split($1,a,"/"); print a[n], $3 }' "$T/cards")"
rm -rf "$S/net/wlan0" "$S/dev/0000:02:00.0/driver"
wifi_cards_save "$T/cards"
is "and not forgotten when it vanishes" 1 "$(grep -c fakewifi "$T/cards")"
wifi_cards_restart "$T/cards"
is "a card without its driver gets it back" "0000:02:00.0" "$(cat "$S/drv/fakewifi/bind")"
rm -rf "$S/drv/fakewifi"; wifi_cards_restart "$T/cards"
is "a missing driver is loaded" fakewifi "$(cat "$S/modprobe")"
rm -rf "${S:?}/dev"; wifi_cards_restart "$T/cards"
is "a missing card is searched for" 1 "$(cat "$S/rescan")"
unset SYS_NET PCI_RESCAN WIFI_PAUSE; unset -f modprobe

# a question counts only until it is answered
# shellcheck disable=SC2317,SC2329
runuser() { cat "$T/pane"; }
asks() { if agent_asks claude; then echo yes; else echo no; fi; }
printf 'Trust this folder?\n\n> No, cancel\n  Yes, I trust this folder\n\nenter to confirm\n' > "$T/pane"; is "claude's list is a question" yes "$(asks)"
printf 'Enable Remote Control? (y/n) \n' >> "$T/pane"; is "so is y or n" yes "$(asks)"
printf 'Connected\nhttps://claude.ai/code?environment=e1\n' >> "$T/pane"; is "an answered one is not, also while it is still on the screen" no "$(asks)"
: > "$T/pane"; is "an empty screen is not" no "$(asks)"
unset -f runuser

# the wrong machine must not be remembered as the box
mkdir -p "$T/bin" "$T/o/ssh"; printf 'BOX_NAME=box\nBOX_USER=sam\nAGENTS=claude\n' > "$T/o/oldtop.conf"
printf '#!/bin/sh\necho wrong >> "%s"; echo "Permission denied"; exit 255\n' "$T/o/ssh/known_hosts" > "$T/bin/ssh"; chmod +x "$T/bin/ssh"
echo right > "$T/o/ssh/known_hosts"; echo "old config" > "$T/o/ssh_config"
o=$(PATH="$T/bin:$PATH" OLDTOP_OUT=$T/o OLDTOP_CONF=$T/o/oldtop.conf OLDTOP_WAIT=0 bash "$ROOT/scripts/connect.sh" 10.0.0.9 2>&1)
has "wrong address is reported" "could not reach it" "$o"
is "its key is forgotten" right "$(cat "$T/o/ssh/known_hosts")"
is "the old address stays" "old config" "$(cat "$T/o/ssh_config")"
# the box is found in the person's tailscale, also when the wifi keeps devices apart
echo 100.9.9.9 > "$T/right"
# shellcheck disable=SC2016
printf '#!/bin/sh\ngrep -q "HostName $(cat "%s")" "$2" && exit 0\necho "Permission denied"; exit 255\n' "$T/right" > "$T/bin/ssh"
printf '#!/bin/sh\ncat <<Q\n100.1.1.1  mybox   sam@  linux  -\n100.2.2.2  box-1   sam@  linux  active; direct 1.1.1.1:1, tx 1 rx 1\n100.3.3.3  box     sam@  linux  idle; offline, last seen 2d ago\n100.4.4.4  box     sam@  macOS  -\n100.9.9.9  box-2   sam@  linux  -\nQ\n' > "$T/bin/tailscale"; chmod +x "$T/bin/tailscale"
connect() { PATH="$T/bin:$PATH" OLDTOP_OUT=$T/o OLDTOP_CONF=$T/o/oldtop.conf OLDTOP_WAIT=0 OLDTOP_WATCH=0 bash "$ROOT/scripts/connect.sh" 2>&1; }
has "found through tailscale" "connected to 100.9.9.9" "$(connect)"
has "and remembered" "HostName 100.9.9.9" "$(cat "$T/o/ssh_config")"
echo box.local > "$T/right"
has "found on the home network" "connected to box.local" "$(connect)"
echo nowhere > "$T/right"; connect >/dev/null
has "not found: the last address stays" "HostName box.local" "$(cat "$T/o/ssh_config")"
# the scripts look for a new address by themselves
echo 100.9.9.9 > "$T/right"
PATH="$T/bin:$PATH" OLDTOP_OUT=$T/o OLDTOP_CONF=$T/o/oldtop.conf OLDTOP_WAIT=0 bash "$ROOT/scripts/doctor.sh" >/dev/null 2>&1
has "a new address is found again" "HostName 100.9.9.9" "$(cat "$T/o/ssh_config")"

# an agent is found even if it hides its variables
echo 'import subprocess, sys; subprocess.run(["bash", sys.argv[1]], stdin=subprocess.DEVNULL, stderr=subprocess.STDOUT)' > "$T/bin/gemini"
has "an unknown variable does not hide an agent" "for a person" "$(env -u CLAUDECODE -u CODEX_SANDBOX -u CODEX_THREAD_ID -u CODEX_CI python3 "$T/bin/gemini" "$ROOT/scripts/flash.sh")"

# agents can't flash. each script must stop before it does anything
for s in flash.sh wipe-usb.sh add-wifi.sh uninstall.sh update.sh; do
  has "$s stops an agent" "for a person" "$(CLAUDECODE=1 "$ROOT/scripts/$s" </dev/null 2>&1)"
  has "$s stops without a terminal" "a person" "$(env -u CLAUDECODE -u CODEX_SANDBOX -u CODEX_THREAD_ID -u CODEX_CI "$ROOT/scripts/$s" </dev/null 2>&1)"
done
finish
