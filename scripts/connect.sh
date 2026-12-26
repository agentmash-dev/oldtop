#!/usr/bin/env bash
# finds the box and remembers its address in out/ssh_config.
#   connect.sh              look for it in your tailscale and as <name>.local, for up to 10 minutes
#   connect.sh <address>    use this address, like the tailscale one
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
for f in common progress wifi config remote; do
  # shellcheck source=/dev/null
  . "$here/lib/$f.sh"
done
load_config
brand
given=${1:-}
if [ -n "$given" ]; then [[ $given =~ ^[A-Za-z0-9.:_-]+$ ]] && [[ $given != -* ]] || die "that does not look like an address"; fi
old=''; [ -f "$SSH_CONFIG" ] && old=$(cat "$SSH_CONFIG")
known=$OLDTOP_OUT/ssh/known_hosts
known_old=''; [ -f "$known" ] && known_old=$(cat "$known")
# if it was the wrong machine, forget its key and address again
undo() {
  if [ -n "$old" ]; then printf '%s\n' "$old" > "$SSH_CONFIG"; else rm -f "$SSH_CONFIG"; fi
  if [ -n "$known_old" ]; then printf '%s\n' "$known_old" > "$known"; else rm -f "$known"; fi
}
# the box may still be setting itself up. show how far it is, for up to 9 minutes
watch_setup() {
  local out s n total what error shown='' stop=$(( $(date +%s) + ${OLDTOP_WATCH:-540} ))
  while out=$(ssh -F "$SSH_CONFIG" -o BatchMode=yes oldtop /opt/oldtop/scripts/box/screen.sh --line 2>/dev/null); do
    IFS='|' read -r s n total what error <<<"$out"
    [[ $n =~ ^[0-9]+$ && $total =~ ^[1-9][0-9]*$ ]] || return 0
    if [ "$s" = finished ]; then
      if [ -t 1 ]; then printf '\r  %s  \033[K\n' "$(bar 100)"; fi
      say "ok: the box is set up. next: scripts/doctor.sh"; return 0
    fi
    [ -z "$error" ] || what="$what: $error"
    if [ -t 1 ]; then printf '\r  %s  %s\033[K' "$(bar $(( (n - 1) * 100 / total )))" "$what"
    elif [ "$what" != "$shown" ]; then say "step $n of $total: $what"; shown=$what; fi
    if [ "$(date +%s)" -ge "$stop" ]; then echo; say "still working. run this again to keep watching."; return 0; fi
    sleep 5
  done
  return 0
}
end=$(( $(date +%s) + ${OLDTOP_WAIT:-600} ))
say "looking for the box${given:+ at $given}"
while :; do
 for host in ${given:-$(tailnet_addresses) $BOX_NAME.local}; do
  write_ssh_config "$host" "$BOX_USER"
  if err=$(ssh -F "$SSH_CONFIG" -o BatchMode=yes oldtop true 2>&1); then
    say "ok: connected to $host. use: ssh -F '$SSH_CONFIG' oldtop"
    watch_setup
    exit 0
  fi
  undo
  case $err in *"HOST IDENTIFICATION HAS CHANGED"*)
    # another machine in the tailnet may just have a similar name
    [ -n "$given" ] || [ "$host" = "$BOX_NAME.local" ] || continue
    die "this is not the machine we knew. check the address on the laptop's screen. if you just reinstalled it, delete $OLDTOP_OUT/ssh/known_hosts and try again." ;; esac
 done
 [ "$(date +%s)" -lt "$end" ] || break
 sleep 10
done
say "last answer: $err"
die "could not reach it. look at the laptop's screen: it shows its address. then run: scripts/connect.sh <address>"
