#!/usr/bin/env bash
# makes the usb stick. a person runs this, never an agent: it asks for passwords and erases a drive.
#   flash.sh          make the stick
#   flash.sh --list   only show the drives. changes nothing, fine for agents
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
for f in common progress release wifi config disks image; do
  # shellcheck source=/dev/null
  . "$here/lib/$f.sh"
done
min_bytes=3500000000

case ${1:-} in
  --list) show_disks "$min_bytes"; exit ;;
  '') ;;
  *) die "usage: flash.sh [--list]" ;;
esac

require_human
load_config
iso=$OLDTOP_OUT/$UBUNTU_ISO
[ -f "$iso" ] || die "ubuntu is not downloaded yet. run scripts/prepare.sh first"
[ -f "$SSH_KEY.pub" ] || die "no ssh key yet. run scripts/prepare.sh first"

brand
say "this makes an install stick for \"$BOX_NAME\"."
say
say "the stick will hold your wifi password in plain text, and a scrambled copy of the laptop password."
say "a token you paste is on it in plain text too. treat it like a key. after the install you can erase it with scripts/wipe-usb.sh"
say
# look for the stick first, so nobody types passwords for nothing. the full check comes again before writing
until [ -n "$(usable_disks "$min_bytes")" ]; do
  show_disks "$min_bytes"
  say
  [ "$(ask 'plug in a usb stick of 4 GB or more and press enter (or type stop): ')" != stop ] || die "stopped. nothing was changed."
  sleep 3
done
say "ok: found a usb stick"
say
say "step 1 of 5: a password for the laptop"

while :; do
  pw=$(ask_secret "pick a password for \"$BOX_USER\" on the laptop (8 or more characters): ")
  [ "${#pw}" -ge 8 ] || { say "too short."; continue; }
  [ "$pw" = "$(ask_secret 'type it again: ')" ] && break
  say "they don't match."
done
hash=$(hash_password "$pw"); unset pw

wifi_pw=''
say; say "step 2 of 5: wifi"
if [ -n "$WIFI_SSID" ]; then
  while :; do
    wifi_pw=$(ask_secret "password for the wifi \"$WIFI_SSID\" (enter if it has none): ")
    wifi_check "$WIFI_SSID" "$wifi_pw" && break
  done
else
  say "no wifi set. the laptop needs a network cable."
fi

LOGINS=''
for a in $AGENTS; do
  case $a in
    claude) say; say "sign in to claude with a token? the laptop is then signed in from the first start."
      say "get one with \"claude setup-token\". but the claude app on your phone can't reach the laptop that way." ;;
    codex) say; say "sign in to codex with an openai api key or a codex access token?" ;;
    *) continue ;;
  esac
  while :; do
    t=$(ask_token "paste it here (or press enter to sign in later): ")
    [ -n "$t" ] || break
    if token_check "$a" "$t"; then LOGINS="$LOGINS$a $t
"; break; fi
  done
done
unset t

umask 077
img=$(mktemp "$OLDTOP_OUT/usb-image.XXXXXX")
trap 'rm -f "$img"' EXIT INT TERM
say; say "step 3 of 5: building the image. this takes a moment"
build_image "$iso" "$img" "$hash" "$wifi_pw"
unset hash wifi_pw LOGINS

say; say "step 4 of 5: pick the usb stick"
line=$(pick_disk "$(file_size "$img")" "everything on the drive you pick will be erased. this can't be undone.") || exit 1
id=${line%%|*}
say; say "step 5 of 5: writing to $id ($(echo "$line" | cut -d'|' -f9), $(human_size "$(echo "$line" | cut -d'|' -f2)")). your computer may ask for its password."
say "this takes a few minutes. don't pull the stick."
write_to_disk "$img" "$line" || die "writing failed"
verify_disk "$img" "$line" || die "the stick does not match the image. try again or use another stick."
eject_disk "$id"
say
say "done. the stick is ready and safe to pull."
say "next: put it in the laptop, turn the laptop on and tap the boot menu key (hp: esc, then f9)."
say "tell your agent \"the stick is ready\"."
