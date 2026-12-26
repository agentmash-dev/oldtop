#!/usr/bin/env bash
# erases the install stick, so the wifi password on it is gone. a person runs this.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
for f in common progress disks; do
  # shellcheck source=/dev/null
  . "$here/lib/$f.sh"
done
require_human
brand
line=$(pick_disk 1000000 "the start of the drive, with everything oldtop put there, will be overwritten.") || exit 1
say "erasing. this takes a few minutes."
wipe_disk "$line" || die "erasing failed"
eject_disk "${line%%|*}"
say "done. your computer will offer to format the stick next time you plug it in."
say "flash memory can keep hidden old copies. if you lose the stick, change your wifi password."
