#!/usr/bin/env bash
# shellcheck disable=SC1090,SC1091,SC2034,SC2086,SC2329
# the drive picker, against fake disks. nothing here touches a real one.
. "$(dirname "$0")/lib.sh"
. "$ROOT/scripts/lib/common.sh"
. "$ROOT/scripts/lib/progress.sh"
. "$ROOT/scripts/lib/disks.sh"
GB=1000000000
v() { disk_verdict "$1" $((3 * GB)); }

is "usb stick" ok "$(v "disk4|$((32*GB))|external|yes|usb|physical|no|safe|SanDisk Ultra")"
has "internal" "internal disk" "$(v "disk0|$((500*GB))|internal|no|nvme|physical|no|safe|SSD")"
has "internal that says removable" "internal disk" "$(v "sda|$((500*GB))|internal|yes|sata|physical|no|safe|HDD")"
has "sata called external" "not connected by usb" "$(v "sda|$((500*GB))|external|yes|sata|physical|no|safe|HDD")"
has "usb backup drive" "fixed disk" "$(v "disk5|$((2000*GB))|external|no|usb|physical|no|safe|My Passport")"
has "running from usb" "runs from it" "$(v "sdb|$((64*GB))|external|yes|usb|physical|yes|safe|Stick")"
has "in use" "in use" "$(v "sdb|$((64*GB))|external|yes|usb|physical|no|busy|Stick")"
has "disk image" "not a physical" "$(v "disk6|$((8*GB))|external|yes|usb|virtual|no|safe|Image")"
has "too small" "too small" "$(v "sdb|$GB|external|yes|usb|physical|no|safe|Stick")"
has "no size" "size" "$(v "sdb||external|yes|usb|physical|no|safe|Stick")"
has "odd size" "size" "$(v "sdb|12x|external|yes|usb|physical|no|safe|Stick")"
has "no model" "fully" "$(v "sdb|$((8*GB))|external|yes|usb|physical|no|safe|")"
has "empty line" "no:" "$(v "")"
has "unknown words" "no:" "$(v "sdb|$((8*GB))|maybe|yes|usb|physical|no|safe|Stick")"
has "system unknown" "no:" "$(v "sdb|$((8*GB))|external|yes|usb|physical||safe|Stick")"

# ---- linux, through fake lsblk and findmnt
uname() { echo Linux; }
FIX=$T/linux; mkdir -p "$FIX"
findmnt() { local mp=''; while [ $# -gt 0 ]; do [ "$1" = --mountpoint ] && mp=$2; shift; done; cat "$FIX/mnt$(echo "$mp" | tr / _)" 2>/dev/null; }
lsblk() {
  case "$*" in
    *"-P -o"*) cat "$FIX/disks" ;;
    *"-nrso NAME,TYPE"*) cat "$FIX/parents$(echo "${*: -1}" | tr / _)" 2>/dev/null ;;
    *"-nro MOUNTPOINT"*) cat "$FIX/mounts$(echo "${*: -1}" | tr / _)" 2>/dev/null ;;
  esac
}
cat > "$FIX/disks" <<'D'
NAME="nvme0n1" SIZE="512110190592" RM="0" TRAN="nvme" TYPE="disk" RO="0" MODEL="Samsung SSD"
NAME="sda" SIZE="1000204886016" RM="1" TRAN="sata" TYPE="disk" RO="0" MODEL="WDC hot swap"
NAME="sdb" SIZE="31914983424" RM="1" TRAN="usb" TYPE="disk" RO="0" MODEL="Ultra | Fit"
NAME="sdc" SIZE="2000398934016" RM="0" TRAN="usb" TYPE="disk" RO="0" MODEL="Backup"
NAME="sdd" SIZE="31914983424" RM="1" TRAN="usb" TYPE="disk" RO="0" MODEL="Used for swap"
NAME="mmcblk0" SIZE="62537072640" RM="1" TRAN="mmc" TYPE="disk" RO="0" MODEL="eMMC"
NAME="loop0" SIZE="4096" RM="0" TRAN="" TYPE="loop" RO="1" MODEL=""
D
echo /dev/mapper/vg-root > "$FIX/mnt_"
printf 'vg-root lvm\nluks crypt\nnvme0n1p3 part\nnvme0n1 disk\n' > "$FIX/parents_dev_mapper_vg-root"
printf '\n/media/me/STICK\n' > "$FIX/mounts_dev_sdb"
printf '\n[SWAP]\n' > "$FIX/mounts_dev_sdd"
is "linux: only the stick is left" sdb "$(usable_disks $((3*GB)) | cut -d'|' -f1)"
is "linux: a | in the model can't shift fields" "Ultra Fit" "$(usable_disks $((3*GB)) | cut -d'|' -f9)"
is "linux: system disk found through lvm and luks" yes "$(disk_line nvme0n1 | cut -d'|' -f7)"
echo /dev/sdb2 > "$FIX/mnt_"; printf 'sdb2 part\nsdb disk\n' > "$FIX/parents_dev_sdb2"
is "linux: running from the only stick" "" "$(usable_disks $((3*GB)))"
echo rpool/ROOT > "$FIX/mnt_"
is "linux: unknown root disk means no drive at all" "" "$(usable_disks $((3*GB)) 2>/dev/null)"
echo /dev/mapper/vg-root > "$FIX/mnt_"

# ---- what the person types
picked=$(usable_disks $((3*GB)))
ask() { printf '%s' "$ANSWER"; }
has "there is a drive to pick" sdb "$picked"
ANSWER=sdb;  is "typed the id" "$picked" "$(pick_disk $((3*GB)) x 2>/dev/null)"
for ANSWER in '' y yes 1 sda nvme0n1 sdc 'sdb ' /dev/sdb SDB '.*'; do
  is "typed '$ANSWER'" "" "$(pick_disk $((3*GB)) x 2>/dev/null)"
done
# a swapped drive between picking and writing
recheck_disk "$picked" $((3*GB)) && r=same || r=changed; is "recheck, same drive" same $r
sed -i.bak 's/NAME="sdb" SIZE="31914983424"/NAME="sdb" SIZE="64000000000"/' "$FIX/disks"
recheck_disk "$picked" $((3*GB)) && r=same || r=changed; is "recheck, other drive" changed $r
sudo() { echo "$*" >> "$T/sudo.log"; }; unmount_disk() { :; }
echo x > "$T/img"; write_to_disk "$T/img" "$picked" 2>/dev/null
is "nothing is written to a swapped drive" "" "$(grep dd "$T/sudo.log" 2>/dev/null)"
unset -f uname lsblk findmnt sudo

# ---- macos, with real plist parsing. only runs on a mac
if [ "$(uname -s)" = Darwin ]; then
  M=$T/mac; mkdir -p "$M"
  pl() { printf '<?xml version="1.0" encoding="UTF-8"?><plist version="1.0"><dict>%s</dict></plist>' "$1"; }
  s() { printf '<key>%s</key><string>%s</string>' "$1" "$2"; }
  b() { printf '<key>%s</key><%s/>' "$1" "$2"; }
  d() { pl "$(b Internal "$1")$(b RemovableMedia "$2")$(s BusProtocol "$3")$(s VirtualOrPhysical "$4")$(s MediaName "$5")<key>Size</key><integer>$6</integer>"; }
  apfs="$(s ParentWholeDisk disk3)$(s FilesystemType apfs)"
  store() { printf '<key>APFSPhysicalStores</key><array><dict>%s</dict></array>' "$(s APFSPhysicalStore "$1")"; }
  pl "$apfs$(store disk0s2)" > "$M/root"
  pl '<key>WholeDisks</key><array><string>disk0</string><string>disk4</string><string>disk5</string><string>disk6</string><string>disk7</string></array>' > "$M/list"
  d true false "Apple Fabric" Unknown "APPLE SSD" 1000555581440 > "$M/disk0"
  d false true USB Physical "Ultra Fit" 31914983424 > "$M/disk4"
  d false false USB Physical "My Passport" 2000398934016 > "$M/disk5"
  d true true "Secure Digital" Physical "Built In SDXC Reader" 64000000000 > "$M/disk6"
  d false true "PCI-Express" Physical "Thunderbolt SSD" 1000000000000 > "$M/disk7"
  diskutil() { case "$*" in "info -plist /") cat "$M/root" ;; "list -plist physical") cat "$M/list" ;; "info -plist "*) cat "$M/$3" ;; esac; }
  is "mac: only the stick is left" disk4 "$(usable_disks $((3*GB)) | cut -d'|' -f1)"
  is "mac: internal disk is the system disk" yes "$(disk_line disk0 | cut -d'|' -f7)"
  pl "$apfs$(store disk4s2)" > "$M/root"
  is "mac: running from the usb disk" "" "$(usable_disks $((3*GB)))"
  pl "$apfs" > "$M/root"
  is "mac: unknown root disk means no drive at all" "" "$(usable_disks $((3*GB)) 2>/dev/null)"
fi
# the image goes through a progress bar on its way. every byte must arrive
head -c 9437184 /dev/urandom > "$T/big"
is "the progress bar changes nothing" "$(cksum < "$T/big")" "$(meter 9437184 x < "$T/big" 2>/dev/null | dd ibs=65536 obs=1048576 2>/dev/null | cksum)"
finish
