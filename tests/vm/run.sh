#!/usr/bin/env bash
# the full thing: build the usb image, install ubuntu from it in a vm, cut the power, check that all comes back.
# needs linux with kvm: sudo apt install qemu-system-x86 ovmf xorriso mtools dosfstools fdisk python3-pyte openssl openssh-client curl
# takes 5 GB of memory per vm (8 for nousb), two processors each, and about 30 GB of disk in tests/vm/work.
#   run.sh            both installs, side by side
#   run.sh online     only the one with internet
#   run.sh offline    only the one that gets internet after the install
#   run.sh nousb      start the installer from the laptop's own disk, then erase that disk
# SECURE_BOOT=yes run.sh ...  with secure boot on.  MEMORY=7168 run.sh ...  with less memory, in MB
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
root=$(cd "$here/../.." && pwd)
work=${OLDTOP_VM_WORK:-$here/work}
export OLDTOP_OUT=$work/out OLDTOP_CONF=$work/out/oldtop.conf
for f in common release wifi config image; do
  # shellcheck source=/dev/null
  . "$root/scripts/lib/$f.sh"
done
[ -w /dev/kvm ] || die "no access to /dev/kvm"
for c in qemu-system-x86_64 qemu-img xorriso python3 ssh mcopy mkfs.vfat sfdisk; do have $c || die "missing: $c"; done
python3 -c 'import pyte' 2>/dev/null || die "missing: python3-pyte"

mkdir -p "$OLDTOP_OUT"
printf 'BOX_NAME=vmbox\nBOX_USER=sam\nWIFI_SSID=not here\nAGENTS=claude codex\n' > "$OLDTOP_CONF"
"$root/scripts/prepare.sh"
load_config
image=$work/usb.img
if [ ! -f "$work/serial.iso" ]; then
  # only for the test: the same iso, but the installer also shows up on the serial port
  xorriso -osirrox on -indev "$OLDTOP_OUT/$UBUNTU_ISO" -extract /boot/grub/grub.cfg "$work/grub.cfg" >/dev/null 2>&1
  chmod u+w "$work/grub.cfg"
  sed -i -E 's|(linux[[:space:]]+/casper/[^ ]*vmlinuz)|\1 console=tty0 console=ttyS0,115200|' "$work/grub.cfg"
  grep -q ttyS0 "$work/grub.cfg" || die "could not change the boot menu for the test"
  xorriso -indev "$OLDTOP_OUT/$UBUNTU_ISO" -outdev "$work/serial.iso" -boot_image any replay \
    -map "$work/grub.cfg" /boot/grub/grub.cfg >/dev/null 2>&1
fi
hash=$(hash_password vm-password)
build_image "$work/serial.iso" "$image" "$hash" vm-wifi-secret
# like a real stick: bigger than the image. ubuntu only touches the partitions if there is room
truncate -s 16G "$image"
# a laptop disk like the setup app would leave it: the old system's space, then our small partition
nousb=$work/nousb.img
rm -rf "$work/start" "$nousb" "$work/part.img"
build_start_files "$work/serial.iso" "$work/start" "$hash" vm-wifi-secret
truncate -s 4G "$work/part.img"
mkfs.vfat -F 32 -n CIDATA "$work/part.img" >/dev/null
mcopy -s -Q -i "$work/part.img" "$work"/start/* "$work"/start/.disk ::/
truncate -s 40G "$nousb"
printf 'label: gpt\nsize=30GiB\nsize=4GiB, type=C12A7328-F81F-11D2-BA4B-00A0C93EC93B\n' | sfdisk -q "$nousb"
dd if="$work/part.img" of="$nousb" bs=1M seek=30721 conv=notrunc,sparse status=none
rm -rf "$work/start" "$work/part.img"

pids=''
for s in ${1:-online offline}; do
  # github's machine only shows a log at the end, so there it is also printed right away
  python3 -u "$here/drive.py" "$s" "$work" > >(if [ -n "${CI:-}" ]; then tee "$work/$s.log"; else cat > "$work/$s.log"; fi) 2>&1 &
  pids="$pids $s:$!"
done
rc=0
for p in $pids; do
  if wait "${p#*:}"; then say "${p%%:*}: passed"; else say "${p%%:*}: FAILED"; rc=1; fi
  grep -E '^(ok|FAIL|step|error)' "$work/${p%%:*}.log" || tail -n 30 "$work/${p%%:*}.log"
done
exit $rc
