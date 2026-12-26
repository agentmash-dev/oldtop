# shellcheck shell=bash
# which drives may be erased. read this before changing it: a mistake here costs someone their files.
#
# every disk becomes one line, fields split by "|":
#   id|bytes|location|removable|bus|kind|system|mounts|model
# then disk_verdict decides from that line alone, so tests can feed it fake disks.
# anything unknown or missing means refuse.

disk_verdict() { # line min_bytes -> "ok" or "no: reason"
  local id bytes location removable bus kind system mounts model
  IFS='|' read -r id bytes location removable bus kind system mounts model <<EOF_LINE
$1
EOF_LINE
  [ -n "$id" ] && [ -n "$model" ]  || { echo "no: the system did not describe it fully"; return; }
  [ "$system" = no ]          || { echo "no: this computer runs from it"; return; }
  [ "$kind" = physical ]      || { echo "no: it is not a physical disk"; return; }
  [ "$location" = external ]  || { echo "no: it is an internal disk"; return; }
  [ "$bus" = usb ]            || { echo "no: it is not connected by usb"; return; }
  [ "$removable" = yes ]      || { echo "no: it is a fixed disk, not a usb stick"; return; }
  [ "$mounts" = safe ]        || { echo "no: part of it is in use by this computer"; return; }
  case $bytes in ''|*[!0-9]*) echo "no: its size is unknown"; return ;; esac
  [ "$bytes" -ge "${2:-0}" ]  || { echo "no: it is too small"; return; }
  echo ok
}

clean_field() { printf '%s' "$1" | tr '|\t\r\n' '    ' | sed 's/^ *//; s/ *$//; s/  */ /g'; }

# ---- macos

mac_key() { # plist-file key
  plutil -extract "$2" raw -o - "$1" 2>/dev/null || true
}

mac_system_disks() { # whole disks behind / , one per line. fails if unsure
  local t p i s found=''
  t=$(mktemp) || return 1
  diskutil info -plist / > "$t" 2>/dev/null || { rm -f "$t"; return 1; }
  p=$(mac_key "$t" ParentWholeDisk)
  [ -n "$p" ] && { echo "$p"; }
  i=0
  while :; do
    s=$(mac_key "$t" "APFSPhysicalStores.$i.APFSPhysicalStore")
    [ -n "$s" ] || break
    echo "$s" | sed -E 's/^(disk[0-9]+).*/\1/'
    found=1
    i=$((i + 1))
  done
  # an apfs root without a known physical disk is not good enough
  if [ "$(mac_key "$t" FilesystemType)" = apfs ] && [ -z "$found" ]; then rm -f "$t"; return 1; fi
  rm -f "$t"
  [ -n "$p" ]
}

mac_disks() {
  local sys list t i id internal removable bus kind loc rem system model
  sys=$(mac_system_disks) || { echo "can't tell which disk this mac runs from" >&2; return 1; }
  list=$(mktemp) && t=$(mktemp) || return 1
  diskutil list -plist physical > "$list" 2>/dev/null || { rm -f "$list" "$t"; return 1; }
  i=0
  while :; do
    id=$(mac_key "$list" "WholeDisks.$i")
    [ -n "$id" ] || break
    i=$((i + 1))
    diskutil info -plist "$id" > "$t" 2>/dev/null || continue
    internal=$(mac_key "$t" Internal)
    removable=$(mac_key "$t" RemovableMedia)
    bus=$(mac_key "$t" BusProtocol | tr '[:upper:]' '[:lower:]')
    # "diskutil list physical" already left out disk images. some real disks say "Unknown" here.
    kind=physical; [ "$(mac_key "$t" VirtualOrPhysical)" = Virtual ] && kind=virtual
    model=$(mac_key "$t" MediaName)
    loc=internal; [ "$internal" = false ] && loc=external
    rem=no; [ "$removable" = true ] && rem=yes
    system=no; printf '%s\n' "$sys" | grep -qx "$id" && system=yes
    printf '%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$id" "$(mac_key "$t" Size)" "$loc" "$rem" \
      "$(clean_field "$bus")" "$kind" "$system" safe "$(clean_field "$model")"
  done
  rm -f "$list" "$t"
}

# ---- linux

linux_system_disks() { # whole disks behind the running system. fails if unsure
  local mp src names all=''
  for mp in / /boot /boot/efi /usr /home /var; do
    src=$(findmnt -nvo SOURCE --mountpoint "$mp" 2>/dev/null | head -n 1) || true
    if [ -z "$src" ]; then [ "$mp" = / ] && return 1; continue; fi
    names=$(lsblk -nrso NAME,TYPE "$src" 2>/dev/null | awk '$2 == "disk" { print $1 }')
    # zfs, network or overlay roots have no block device we can follow
    if [ -z "$names" ]; then [ "$mp" = / ] && return 1; continue; fi
    all="$all$names
"
  done
  printf '%s' "$all" | sort -u
}

pair() { # line key: one value out of lsblk -P output, without eval
  printf '%s\n' "$1" | sed -nE "s/^(.* )?$2=\"([^\"]*)\".*/\\2/p"
}

linux_disks() {
  local sys line id system mounts rem bus m loc
  sys=$(linux_system_disks) || { echo "can't tell which disk this computer runs from" >&2; return 1; }
  lsblk -b -d -n -P -o NAME,SIZE,RM,TRAN,TYPE,RO,MODEL 2>/dev/null | while IFS= read -r line; do
    [ "$(pair "$line" TYPE)" = disk ] || continue
    id=$(pair "$line" NAME)
    bus=$(pair "$line" TRAN)
    rem=no; [ "$(pair "$line" RM)" = 1 ] && rem=yes
    # linux has no "internal" flag. usb is the only bus we treat as external.
    loc=internal; [ "$bus" = usb ] && loc=external
    system=no; printf '%s\n' "$sys" | grep -qx "$id" && system=yes
    mounts=safe
    while IFS= read -r m; do
      case $m in ''|/media/*|/run/media/*|/mnt/*) ;; *) mounts=busy ;; esac
    done <<EOF_MOUNTS
$(lsblk -nro MOUNTPOINT "/dev/$id" 2>/dev/null)
EOF_MOUNTS
    printf '%s|%s|%s|%s|%s|%s|%s|%s|%s\n' "$id" "$(pair "$line" SIZE)" "$loc" "$rem" "$bus" physical \
      "$system" "$mounts" "$(clean_field "$(pair "$line" MODEL)")"
  done
}

# ---- both

all_disks() {
  case $(uname -s) in
    Darwin) mac_disks ;;
    Linux)  linux_disks ;;
    *) echo "only macos and linux can flash for now" >&2; return 1 ;;
  esac
}

usable_disks() { # min_bytes
  local lines line
  lines=$(all_disks) || return 1
  printf '%s\n' "$lines" | while IFS= read -r line; do
    [ -n "$line" ] || continue
    if [ "$(disk_verdict "$line" "$1")" = ok ]; then printf '%s\n' "$line"; fi
  done
}

disk_line() { all_disks | awk -F'|' -v id="$1" '$1 == id'; }

show_disks() { # min_bytes: every disk, and why it can or can't be used
  local lines line v
  lines=$(all_disks) || return 1
  printf '%s\n' "$lines" | while IFS= read -r line; do
    [ -n "$line" ] || continue
    v=$(disk_verdict "$line" "$1")
    printf '  %-9s %-10s %-32s %s\n' "$(echo "$line" | cut -d'|' -f1)" \
      "$(human_size "$(echo "$line" | cut -d'|' -f2)")" "$(echo "$line" | cut -d'|' -f9)" \
      "$([ "$v" = ok ] && echo 'can be used' || echo "refused, ${v#no: }")"
  done
}

# prints the chosen line. the person has to type the id, even when there is only one drive.
pick_disk() { # min_bytes what-happens
  local lines line id
  lines=$(usable_disks "$1") || return 1
  {
    echo; echo "drives on this computer:"
    show_disks "$1"; echo
  } >&2
  if [ -z "$lines" ]; then
    echo "no usb stick found that is safe to use. plug one in and run this again." >&2
    return 1
  fi
  echo "$2" >&2
  id=$(ask "type the id of the drive to erase (or press enter to stop): ") || return 1
  [ -n "$id" ] || { echo "stopped. nothing was changed." >&2; return 1; }
  line=$(printf '%s\n' "$lines" | awk -F'|' -v id="$id" '$1 == id')
  [ -n "$line" ] || { echo "\"$id\" is not one of the drives that can be used. nothing was changed." >&2; return 1; }
  printf '%s\n' "$line"
}

unmount_disk() {
  if [ "$(uname -s)" = Darwin ]; then
    diskutil unmountDisk "/dev/$1" >/dev/null
  else
    local p
    lsblk -nrpo NAME,MOUNTPOINT "/dev/$1" | awk 'NF > 1 { print $1 }' | while IFS= read -r p; do
      sudo umount "$p" || exit 1
    done
  fi
}

raw_device() { if [ "$(uname -s)" = Darwin ]; then echo "/dev/r$1"; else echo "/dev/$1"; fi; }

# the last check, right before writing: same drive, still allowed
recheck_disk() { # line min_bytes
  local id now
  id=${1%%|*}
  now=$(disk_line "$id") || return 1
  [ "$now" = "$1" ] && [ "$(disk_verdict "$now" "$2")" = ok ]
}

write_to_disk() { # file line
  local id dev size
  id=${2%%|*}; size=$(file_size "$1")
  # forget an earlier sudo, so a person has to type the password now
  sudo -k; sudo -v || return 1
  unmount_disk "$id" || return 1
  recheck_disk "$2" "$size" || { echo "the drive changed. nothing was written." >&2; return 1; }
  dev=$(raw_device "$id")
  # the image is padded to 1 MiB blocks, which raw devices on macos need
  # dd collects what comes through the pipe into full blocks again
  local fast=''; [ "$(uname -s)" = Darwin ] || fast='oflag=direct conv=fsync'
  # shellcheck disable=SC2086
  ( set -o pipefail; meter "$size" "writing" < "$1" | sudo dd of="$dev" ibs=65536 obs=1048576 $fast 2>/dev/null ) || return 1
  sync
}

wipe_disk() { # line: overwrites the part of the stick that oldtop wrote
  local id=${1%%|*} blocks total
  total=$(echo "$1" | cut -d'|' -f2)
  # the oldtop image is about 3 GB. 4 GB covers it.
  blocks=4000
  if [ $((total / 1048576)) -lt "$blocks" ]; then blocks=$((total / 1048576)); fi
  sudo -k; sudo -v || return 1
  unmount_disk "$id" || return 1
  recheck_disk "$1" 0 || { echo "the drive changed. nothing was written." >&2; return 1; }
  ( set -o pipefail; dd if=/dev/zero bs=1048576 count="$blocks" 2>/dev/null | meter $((blocks * 1048576)) "erasing" |
    sudo dd of="$(raw_device "$id")" ibs=65536 obs=1048576 2>/dev/null ) || return 1
  sync
}

verify_disk() { # file line: read it back and compare
  local dev size
  size=$(file_size "$1"); dev=$(raw_device "${2%%|*}")
  if [ "$(uname -s)" = Darwin ]; then diskutil unmountDisk "/dev/${2%%|*}" >/dev/null 2>&1 || true
  else sudo blockdev --flushbufs "$dev"; fi
  sudo dd if="$dev" bs=1048576 count=$((size / 1048576)) 2>/dev/null | meter "$size" "checking" | cmp -s - "$1"
}

eject_disk() {
  if [ "$(uname -s)" = Darwin ]; then diskutil eject "/dev/$1" >/dev/null 2>&1 || true
  else sync; have udisksctl && udisksctl power-off -b "/dev/$1" >/dev/null 2>&1 || true; fi
}
