# shellcheck shell=bash
# builds the usb image: the ubuntu iso plus one small extra partition, CIDATA, with the answers for
# the installer and the oldtop scripts. the only change to ubuntu is one word in its boot menu.

find_openssl() { # one that can make sha-512 password hashes. the one macos ships can't
  local o
  for o in openssl /opt/homebrew/opt/openssl@3/bin/openssl /usr/local/opt/openssl@3/bin/openssl; do
    if have "$o" && printf 'x' | "$o" passwd -6 -stdin >/dev/null 2>&1; then echo "$o"; return; fi
  done
  return 1
}

hash_password() { # password -> sha-512 crypt. passed on stdin so it never shows in the process list
  local o
  o=$(find_openssl) || die "need openssl 3. on a mac: brew install openssl@3"
  printf '%s\n' "$1" | "$o" passwd -6 -stdin
}

write_user_data() { # file password-hash public-key
  # the words between @ are filled in here, and by windows/lib.ps1. every value is json.
  KEYBOARD=$(json_str "$KEYBOARD") TIMEZONE=$(json_str "$TIMEZONE") BOX_NAME=$(json_str "$BOX_NAME") \
  BOX_USER=$(json_str "$BOX_USER") PASSWORD_HASH=$(json_str "$2") SSH_KEYS="[$(json_str "$3")]" awk '
    { if (match($0, /@[A-Z_]+@/))
        $0 = substr($0, 1, RSTART - 1) ENVIRON[substr($0, RSTART + 1, RLENGTH - 2)] substr($0, RSTART + RLENGTH)
      print }' "$OLDTOP_ROOT/scripts/lib/user-data.yaml" > "$1"
}

make_seed_dir() { # dir password-hash wifi-password
  local d=$1 pub agent token
  pub=$(cat "$SSH_KEY.pub") || die "no ssh key yet. run scripts/prepare.sh first"
  mkdir -p "$d/oldtop" "$d/private/wifi"
  : > "$d/meta-data"
  write_user_data "$d/user-data" "$2" "$pub"
  cp -R "$OLDTOP_ROOT/scripts" "$d/oldtop/scripts"
  cp "$OLDTOP_ROOT/LICENSE" "$OLDTOP_ROOT/THIRD_PARTY.md" "$d/oldtop/"
  if [ -n "$WIFI_SSID" ]; then
    printf '%s\n%s\n%s\n' "$WIFI_SSID" "$3" "$WIFI_HIDDEN" > "$d/private/wifi/1.net"
  fi
  # LOGINS: lines like "claude <token>". optional
  if [ -n "${LOGINS:-}" ]; then
    mkdir -p "$d/private/logins"
    while read -r agent token; do [ -z "$token" ] || printf '%s\n' "$token" > "$d/private/logins/$agent"; done <<<"$LOGINS"
  fi
  printf 'BOX_NAME=%s\nBOX_USER=%s\nAGENTS=%s\n' "$BOX_NAME" "$BOX_USER" "$AGENTS" > "$d/private/box.conf"
}

boot_option() { # word grub.cfg: adds a word to the line that starts the installer
  sed -E "s|(linux[[:space:]]+/casper/[^ ]*vmlinuz)|\\1 $1|" "$2" > "$2.new" || return 1
  grep -q "vmlinuz $1" "$2.new" || return 1
  mv "$2.new" "$2"
}

# without "nopersistent" ubuntu formats a partition on the stick for its logs. it guesses the number,
# and on a stick made on a mac it hit CIDATA: the answers were gone and the installer hung.
stick_boot_files() { # iso dir: writes the changed grub.cfg and md5sum.txt
  local sum
  xorriso -osirrox on -indev "$1" -extract /boot/grub/grub.cfg "$2/grub.cfg" \
    -extract /md5sum.txt "$2/md5sum.txt" >"$2/log" 2>&1 || { tail -n 20 "$2/log" >&2; return 1; }
  chmod u+w "$2/grub.cfg" "$2/md5sum.txt"
  boot_option nopersistent "$2/grub.cfg" || { echo "could not change ubuntu's boot menu" >&2; return 1; }
  # nobody has to press enter in that menu
  sed 's/^set timeout=.*/set timeout=3/' "$2/grub.cfg" > "$2/grub.new" || return 1
  mv "$2/grub.new" "$2/grub.cfg"
  # ubuntu checks its own files at the start
  sum=$(openssl md5 -r "$2/grub.cfg") || return 1
  sed "s|^[0-9a-f]*  ./boot/grub/grub.cfg\$|${sum%% *}  ./boot/grub/grub.cfg|" "$2/md5sum.txt" > "$2/md5.new" || return 1
  mv "$2/md5.new" "$2/md5sum.txt"
}

build_image() { # iso out.img password-hash wifi-password
  local tmp size pad
  have xorriso || die "need xorriso. on a mac: brew install xorriso. on ubuntu: sudo apt install xorriso"
  tmp=$(mktemp -d) || return 1
  chmod 700 "$tmp"
  # everything secret stays inside this folder and the image
  if ! (
    umask 077
    make_seed_dir "$tmp/seed" "$3" "$4"
    xorriso -as mkisofs -quiet -V CIDATA -J -r -o "$tmp/seed.iso" "$tmp/seed" 2>"$tmp/log" \
      || { cat "$tmp/log" >&2; exit 1; }
    rm -f "$2"
    stick_boot_files "$1" "$tmp" || exit 1
    # number 3, the next free one. newer xorriso versions keep a gap before 4
    xorriso -indev "$1" -outdev "$2" -boot_image any replay \
      -map "$tmp/grub.cfg" /boot/grub/grub.cfg -map "$tmp/md5sum.txt" /md5sum.txt \
      -append_partition 3 0x83 "$tmp/seed.iso" >"$tmp/log" 2>&1 \
      || { tail -n 20 "$tmp/log" >&2; exit 1; }
  ); then rm -rf "$tmp"; rm -f "$2"; return 1; fi
  rm -rf "$tmp"
  # whole 1 MiB blocks, so it can be written and compared on raw devices
  size=$(file_size "$2"); pad=$(( (1048576 - size % 1048576) % 1048576 ))
  if [ "$pad" -gt 0 ]; then head -c "$pad" /dev/zero >> "$2"; fi
}

# the files for starting the installer from a partition on the laptop's own disk, without a usb stick.
# not offered to people yet, only used by tests/vm. the partition must be fat32 and named CIDATA.
# "toram" makes the installer copy itself to memory and let go of the disk, so it needs 8 GB.
build_start_files() { # iso dir password-hash wifi-password
  mkdir -p "$2" || return 1
  xorriso -osirrox on -indev "$1" -extract / "$2" >/dev/null 2>&1 || return 1
  chmod -R u+rwX "$2"
  # fat has no links, and the installer does not need these
  find "$2" -type l -exec rm -f {} +
  ( umask 077; make_seed_dir "$2" "$3" "$4" ) || return 1
  boot_option "toram nopersistent" "$2/boot/grub/grub.cfg"
}
