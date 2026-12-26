#!/usr/bin/env bash
# the parts of the wizard that use the same code as the other scripts. only server.py calls this.
# lines that start with "@" are for the page: "@percent 40". everything else is shown as it is.
set -euo pipefail
wizard=$(cd "$(dirname "$0")" && pwd)
for f in common progress release wifi config disks image; do
  # shellcheck source=/dev/null
  . "$wizard/../scripts/lib/$f.sh"
done
min_bytes=3500000000
export SUDO_ASKPASS=$wizard/askpass.sh
sudo() { command sudo -A "$@"; }

# instead of a bar in the terminal, tell the page how far it is
meter() { python3 "$wizard/meter.py" "$1" "$2"; }

case ${1:-} in
  check) # stdin: "agent token" lines
    load_config
    while read -r agent token; do [ -z "$agent" ] || token_check "$agent" "$token" || exit 1; done ;;
  tools)
    missing=''
    have xorriso || missing=xorriso
    find_openssl >/dev/null || missing="$missing openssl"
    [ -n "$missing" ] || exit 0
    if [ "$(uname -s)" = Darwin ]; then
      # a fresh homebrew may not be on the path yet
      PATH=$PATH:/opt/homebrew/bin:/usr/local/bin
      have brew || die "this mac needs homebrew first. get it at https://brew.sh and then press \"try again\"."
      # shellcheck disable=SC2086
      HOMEBREW_NO_AUTO_UPDATE=1 brew install ${missing/openssl/openssl@3}
    elif have apt-get; then
      export OLDTOP_ASK="to install $missing"
      # shellcheck disable=SC2086
      sudo apt-get install -y $missing
    else die "install these with your system's package tool, then press \"try again\": $missing"; fi ;;
  drives)
    all_disks | while IFS= read -r line; do
      [ -z "$line" ] || printf '%s\t%s\n' "$(disk_verdict "$line" "$min_bytes")" "$line"
    done ;;
  flash)
    # stdin: laptop password, wifi password, the drive's line as the page showed it, then "agent token" lines
    IFS= read -r pw; IFS= read -r wifi_pw; IFS= read -r line
    # shellcheck disable=SC2034  # build_image puts it on the stick
    LOGINS=$(cat)
    load_config
    iso=$OLDTOP_OUT/$UBUNTU_ISO
    [ -f "$iso" ] && [ -f "$SSH_KEY.pub" ] || die "ubuntu is not ready yet"
    [ "${#pw}" -ge 8 ] || die "the laptop password needs 8 or more characters"
    if [ -n "$WIFI_SSID" ]; then wifi_check "$WIFI_SSID" "$wifi_pw" || exit 1; fi
    recheck_disk "$line" "$min_bytes" || die "the drive changed or can't be used. pick it again."
    umask 077
    hash=$(hash_password "$pw"); unset pw
    img=$(mktemp "$OLDTOP_OUT/usb-image.XXXXXX")
    trap 'rm -f "$img"' EXIT
    trap 'exit 1' INT TERM HUP
    say "@label building the image"
    build_image "$iso" "$img" "$hash" "$wifi_pw"
    unset hash wifi_pw LOGINS
    OLDTOP_ASK="to write to $(echo "$line" | cut -d'|' -f9)"
    export OLDTOP_ASK
    say "@label waiting for this computer's password"
    write_to_disk "$img" "$line" || die "writing failed. nothing else was touched."
    verify_disk "$img" "$line" || die "the stick does not match the image. try again or use another stick."
    eject_disk "${line%%|*}"
    # the laptop will be a new machine, so forget the one from an earlier try
    rm -f "$OLDTOP_OUT/ssh/known_hosts" "$OLDTOP_OUT/ssh_config" ;;
  wipe) # stdin: the drive's line as the page showed it
    IFS= read -r line
    OLDTOP_ASK="to erase $(echo "$line" | cut -d'|' -f9)"
    export OLDTOP_ASK
    say "@label waiting for this computer's password"
    wipe_disk "$line" || die "erasing failed"
    eject_disk "${line%%|*}" ;;
  *) die "this is part of the wizard. run ./setup" ;;
esac
