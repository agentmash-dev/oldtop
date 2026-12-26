#!/usr/bin/env bash
# runs a sign-in command and also shows its link as a code to scan:  with-code.sh <command>
# the output only goes through a pipe. nothing is saved, not the link and not what the person types.
set -uo pipefail
cmd=$1
if ! [ -t 0 ] || ! [ -t 1 ] || ! command -v qrencode >/dev/null || ! command -v script >/dev/null; then exec bash -c "$cmd"; fi
read -r rows cols < <(stty size)
# the laptop's own screen can only draw full blocks
if [ "${TERM:-}" = linux ]; then kind=ANSI; else kind=UTF8; fi

draw() {
  local line link='' code
  while IFS= read -r line; do
    [ -z "$link" ] || continue
    link=$(printf '%s\n' "$line" | grep -oE 'https://[]A-Za-z0-9._~:/?#@!$&()*+,;=%[-]+' | head -n 1)
    # a link as wide as the screen may be cut off
    if [ -z "$link" ] || [ "${#link}" -ge "$cols" ]; then continue; fi
    code=$(qrencode -t $kind -m 2 -- "$link") || continue
    [ $(($(printf '%s\n' "$code" | wc -l) + 7)) -le "$rows" ] || continue
    sleep 1 # let the command finish its own text first
    # script leaves the screen in raw mode, where a new line does not go back to the left edge
    printf '\033[2J\033[H%s\r\n%s\r\n\r\nscan this with your phone, or open the link above. \r\nif the page says that the sign-in failed, press ctrl+c here. the next try gets a new link.\r\nif you get a code, type it here and press enter: ' \
      "$link" "${code//$'\n'/$'\r\n'}"
  done
}
pipe=$(mktemp -d) || exit 1
trap 'rm -rf "$pipe"' EXIT
mkfifo "$pipe/out"
draw < "$pipe/out" &
script -qefc "$cmd" -O "$pipe/out"
