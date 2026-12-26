# shellcheck shell=bash
# reaching the box from your computer
SSH_CONFIG=$OLDTOP_OUT/ssh_config

write_ssh_config() { # host user
  local c
  # one block for the person's login, one for the agent user
  c=$(printf 'Host oldtop oldtop-agent\n  HostName %s\n  IdentityFile "%s"\n  IdentitiesOnly yes\n  UserKnownHostsFile "%s"\n  HostKeyAlias oldtop-box\n  StrictHostKeyChecking accept-new\n  ConnectTimeout 10\n  ServerAliveInterval 15\nHost oldtop\n  User %s\nHost oldtop-agent\n  User agent' \
    "$1" "$OLDTOP_OUT/ssh/id_ed25519" "$OLDTOP_OUT/ssh/known_hosts" "$2")
  printf '%s\n' "$c" > "$SSH_CONFIG"
}

# where the box may be, if both computers are in the person's own tailscale. that address never changes,
# and it also works when the wifi keeps devices apart. connect.sh still checks that it is the right machine.
tailnet_addresses() {
  local t
  for t in tailscale /Applications/Tailscale.app/Contents/MacOS/Tailscale; do
    have "$t" || continue
    # no answer in 10 seconds is no answer. macs have no "timeout"
    perl -e 'alarm 10; exec @ARGV' "$t" status 2>/dev/null | awk -v box="$BOX_NAME" '
      BEGIN { box = tolower(box) }
      $4 == "linux" && !/offline/ && $1 ~ /^[0-9.]+$/ {
        name = $2; sub(/\..*/, "", name)
        # a second machine with the same name gets a number behind it
        plain = name; sub(/-[0-9]+$/, "", plain)
        if (name == box || plain == box) print $1
      }'
    return 0
  done
}

# the box may have a new address since the last time
find_box_again() {
  ssh -F "$SSH_CONFIG" -o BatchMode=yes oldtop true >/dev/null 2>&1 ||
    OLDTOP_WAIT=0 OLDTOP_WATCH=0 bash "$OLDTOP_ROOT/scripts/connect.sh" >/dev/null 2>&1 || true
}

box_run() { # command words. gives it a terminal if we have one
  [ -f "$SSH_CONFIG" ] || die "no connection to the box yet. run scripts/connect.sh first"
  find_box_again
  if [ -t 0 ] && [ -t 1 ]; then ssh -t -F "$SSH_CONFIG" oldtop "$@"
  else ssh -F "$SSH_CONFIG" oldtop "$@"; fi
}
