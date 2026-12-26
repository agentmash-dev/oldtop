#!/usr/bin/env bash
# brings an installed box to the version in this folder. nothing is reinstalled, your files and sign-ins stay.
# a person runs it, because it needs the laptop's password. the wizard hands the password over with --password-stdin.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "$here/lib/common.sh"
if on_box; then die "run this on the computer you set the box up from"; fi
# shellcheck source=/dev/null
. "$here/lib/remote.sh"
pw=''
if [ "${1:-}" = --password-stdin ]; then IFS= read -r pw || true; else require_human; fi
[ -f "$SSH_CONFIG" ] || die "no connection to the box yet. run scripts/connect.sh first"
brand
find_box_again
say "copying oldtop to the laptop"
# into the person's own folder, where no agent can change it. the box makes up the name
new=$(COPYFILE_DISABLE=1 tar -C "$here/.." -cf - scripts |
  ssh -F "$SSH_CONFIG" -o BatchMode=yes oldtop 'umask 077; d=$(mktemp -d ~/.oldtop-update.XXXXXX) && tar -C "$d" --no-same-owner -xf - 2>/dev/null && echo "$d"') ||
  die "could not reach the laptop. is it on, and is this computer on the same network or tailscale?"
[[ $new =~ ^/[A-Za-z0-9._/-]+/\.oldtop-update\.[A-Za-z0-9]+$ ]] || die "the laptop gave a strange answer"
run="bash $new/scripts/box/update-box.sh"
if [ -n "$pw" ]; then
  printf '%s\n' "$pw" | ssh -F "$SSH_CONFIG" -o BatchMode=yes oldtop "sudo -S $run; rc=\$?; rm -rf $new; exit \$rc" 2>&1
else
  say "now type the laptop's password"
  ssh -t -F "$SSH_CONFIG" oldtop "sudo $run; rc=\$?; rm -rf $new; exit \$rc"
fi
