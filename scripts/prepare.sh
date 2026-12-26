#!/usr/bin/env bash
# gets everything ready that needs no person and no secrets: tools, answers, ssh key, ubuntu iso.
# safe to run again.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
for f in common progress release wifi config image; do
  # shellcheck source=/dev/null
  . "$here/lib/$f.sh"
done

case $(uname -s) in Darwin|Linux) ;; *) die "run this on macos or linux. windows is not supported yet" ;; esac
missing=''
have xorriso || missing="$missing xorriso"
find_openssl >/dev/null || missing="$missing openssl"
if [ -n "$missing" ]; then
  say "missing tools:$missing"
  if [ "$(uname -s)" = Darwin ]; then say "install with: brew install${missing/ openssl/ openssl@3}"
  else say "install with: sudo apt install$missing   (or your system's package tool)"; fi
  exit 1
fi

brand
umask 077
mkdir -p "$OLDTOP_OUT/ssh"
load_config
say "ok: answers in $OLDTOP_CONF look fine"

if [ ! -f "$SSH_KEY" ]; then
  # no passphrase, so the agent can fix the box by itself. the key only opens this box.
  ssh-keygen -q -t ed25519 -N '' -C "oldtop-$BOX_NAME" -f "$SSH_KEY"
fi
say "ok: ssh key at $SSH_KEY"

iso=$OLDTOP_OUT/$UBUNTU_ISO
if [ ! -f "$iso" ]; then
  done=no; show=-sS; [ ! -t 2 ] || show=--progress-bar
  for url in $UBUNTU_URLS; do
    say "downloading ubuntu $UBUNTU_VERSION (about 3 GB) from ${url%/*}"
    if curl $show -fL --retry 5 --retry-delay 5 -C - -o "$iso.part" "$url"; then done=yes; break; fi
  done
  [ "$done" = yes ] || die "the download failed. run this again, it continues where it stopped."
else
  mv "$iso" "$iso.part"
fi
# shellcheck disable=SC2094
if [ "$(meter "$(file_size "$iso.part")" "checking the download" < "$iso.part" | sha256_of -)" != "$UBUNTU_SHA256" ]; then
  rm -f "$iso.part"
  die "the checksum is wrong, so the file was deleted. run this again."
fi
mv "$iso.part" "$iso"
say "ok: checksum matches"
say
say "ready. now a person plugs in a usb stick, opens their own terminal and runs:"
say "  cd '$OLDTOP_ROOT' && ./scripts/flash.sh"
