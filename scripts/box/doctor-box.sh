#!/usr/bin/env bash
# checks everything on the box and says how to fix what is wrong. changes nothing.
# exit code: 0 all good, 1 something failed
set -uo pipefail
S=/opt/oldtop/scripts
# shellcheck source=/dev/null
. $S/lib/common.sh
# shellcheck source=/dev/null
. $S/lib/wifi.sh
fails=0 warns=0
ok()   { printf 'ok    %s\n' "$1"; }
bad()  { printf 'FAIL  %s\n      fix: %s\n' "$1" "$2"; fails=$((fails + 1)); }
note() { printf 'warn  %s\n      %s\n' "$1" "$2"; warns=$((warns + 1)); }
again="sudo oldtop setup"
conf=/etc/oldtop/box.conf

if [ -f /var/lib/oldtop/setup-done ]; then ok "setup finished"
else bad "setup is not finished. last step: $(cat /var/lib/oldtop/setup-step 2>/dev/null || echo none)" \
  "$again    (log: journalctl -u oldtop-setup)"; fi

# staying awake
if [ "$(busctl get-property org.freedesktop.login1 /org/freedesktop/login1 org.freedesktop.login1.Manager HandleLidSwitch 2>/dev/null)" = 's "ignore"' ]
then ok "closing the lid does nothing"; else bad "closing the lid may put it to sleep" "$again, then restart the laptop"; fi
s=ok; for t in sleep suspend hibernate hybrid-sleep; do [ "$(systemctl is-enabled $t.target 2>/dev/null)" = masked ] || s=bad; done
if [ $s = ok ]; then ok "sleep is off"; else bad "sleep is not fully off" "$again"; fi

# network
if ip -4 route show default | grep -q .; then ok "has a network connection"
else bad "no network" "check the wifi password with: sudo oldtop add-wifi"; fi
if curl -fsS -m 10 -o /dev/null http://connectivity-check.ubuntu.com/ 2>/dev/null; then ok "internet works"
else bad "no internet" "check the router. the box keeps trying by itself"; fi
nets=$(find /etc/oldtop/wifi -name '*.net' 2>/dev/null | wc -l)
if [ -n "$(wifi_ifaces)" ]; then
  if [ "$nets" -eq 0 ]; then note "no wifi saved, so it depends on the cable" "add one: sudo oldtop add-wifi"
  else ok "$nets wifi network(s) saved"; fi
  if systemctl -q is-active oldtop-wifi-watch.timer; then ok "wifi reconnects by itself"; else bad "the wifi watcher is off" "$again"; fi
fi

# getting in
eff=$(sshd -T 2>/dev/null)
if grep -qx 'passwordauthentication no' <<<"$eff" && grep -qx 'permitrootlogin no' <<<"$eff" && grep -qx 'kbdinteractiveauthentication no' <<<"$eff"
then ok "ssh takes keys only"; else bad "ssh may accept passwords" "$again"; fi
fw=$(ufw status 2>/dev/null)
if grep -q '^Status: active' <<<"$fw"; then ok "firewall is on"; else bad "firewall is off" "$again"; fi
if ! have tailscale; then bad "tailscale is not installed" "$again"
else
  ts=$(tailscale status --json 2>/dev/null || echo '{}')
  if [ "$(jq -r '.BackendState // empty' <<<"$ts")" = Running ]; then
    ok "tailscale is connected: $(tailscale ip -4)"
    exp=$(jq -r '.Self.KeyExpiry // empty' <<<"$ts")
    if [ -n "$exp" ]; then note "the tailscale key ends on ${exp%%T*}, then the box drops off" "turn off key expiry at https://login.tailscale.com/admin/machines"; fi
    if grep -q oldtop-lan <<<"$fw"; then note "ssh is also open to the home network" "close it, while connected over tailscale: sudo oldtop lockdown"; fi
  elif [ -f /var/lib/oldtop/tailscale-skipped ]; then note "no tailscale, as you chose. the address can change" "to add it later: sudo oldtop tailscale"
  else bad "tailscale is not connected, so the address can change" "sudo oldtop tailscale"; fi
fi

# agents
if id -nG agent 2>/dev/null | grep -qwE 'sudo|admin|root|lxd|docker'; then bad "the agent user has admin rights" "remove it from those groups with gpasswd -d agent <group>"
elif id agent >/dev/null 2>&1; then ok "agents run as their own user without admin rights"
else bad "there is no agent user" "$again"; fi
for a in $(conf_get $conf AGENTS); do
  if ! runuser -l agent -c "$S/box/agent.sh $a installed" >/dev/null 2>&1; then bad "$a is not installed" "$again"; continue; fi
  if systemctl -q is-enabled "oldtop-agent@$a" 2>/dev/null && systemctl -q is-active "oldtop-agent@$a"; then ok "$a is kept running and starts at boot"
  else bad "$a is not being kept running" "$again"; fi
  st=$(runuser -l agent -c "$S/box/agent.sh $a signed-in" 2>/dev/null); rc=$?
  if [ $rc -ne 0 ]; then bad "$a is not signed in" "sudo oldtop login $a"; continue; fi
  ok "$a is signed in"
  end=$(jq -r '.loginExpiresAt // empty' <<<"$st" 2>/dev/null)
  if [ -n "$end" ]; then
    # may be a date or milliseconds
    if [[ $end =~ ^[0-9]+$ ]]; then e=$((end / 1000)); else e=$(date -d "$end" +%s 2>/dev/null || echo 0); fi
    if [ "$e" -gt 0 ] && [ $((e - $(date +%s))) -lt 864000 ]; then
      note "the $a sign-in ends on $(date -d "@$e" +%F)" "sign in again before that: sudo oldtop login $a"; fi
  fi
  # the agent program itself, not just the loop around it
  if [ -z "$(pgrep -u agent -f "^([^ ]*/)?$a " | head -n 1)" ]; then bad "$a is signed in but not running" "look at it: sudo oldtop attach $a"
  elif agent_asks "$a"; then
    bad "$a is waiting for an answer, so your phone can't reach it yet" "press \"allow\" on the setup page, or run: sudo oldtop attach $a"
  else ok "$a is running"; fi
done

# the machine
use=$(df --output=pcent / | tail -n 1 | tr -dc 0-9)
if [ "$use" -ge 95 ]; then bad "the disk is $use% full" "remove files, for example in /home/agent"; elif [ "$use" -ge 85 ]; then note "the disk is $use% full" "clean up soon"; else ok "disk space"; fi
mem=$(awk '/MemTotal/ { print int($2 / 1024) }' /proc/meminfo)
if [ "$mem" -lt 3700 ]; then note "only $mem MB of memory" "claude code asks for 4 GB or more"; else ok "memory"; fi
for b in "${SYS_POWER:-/sys/class/power_supply}"/BAT*; do
  # some laptops count in energy, others in charge
  for k in energy charge; do
    full=$(cat "$b/${k}_full" 2>/dev/null) new=$(cat "$b/${k}_full_design" 2>/dev/null)
    [[ $full =~ ^[0-9]+$ && $new =~ ^[1-9][0-9]*$ ]] || continue
    h=$((100 * full / new))
    if [ $h -lt 40 ]; then note "the battery holds $h% of what it did when new" "if it looks swollen, stop using the laptop and have it removed"; else ok "battery holds $h%"; fi
    break
  done
done
while read -r b now; do
  case $now in
    full) note "$b charges to 100%, the limit is not on" "$again" ;;
    none) printf 'info  %s\n      %s\n' "$b charges to 100%. this laptop doesn't let linux change that" "look for a battery limit in the bios. some laptops have one" ;;
    long) ok "$b stops charging early, at the laptop's own limit" ;;
    *) ok "$b stops charging at $now%" ;;
  esac
done < <($S/box/battery.sh status)
if [ -f /var/run/reboot-required ]; then note "updates want a restart" "when the agents are idle: sudo reboot"; fi
f=$(systemctl list-units --failed --plain --no-legend 2>/dev/null | awk '{ print $1 }' | tr '\n' ' ')
if [ -n "$f" ]; then note "some services failed: $f" "look with: systemctl status <name>"; fi

echo
echo "$fails failed, $warns warnings"
[ $fails -eq 0 ]
