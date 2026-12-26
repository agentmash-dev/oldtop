#!/usr/bin/env bash
# shows how far the setup is. only reads, changes nothing.
#   screen.sh             until the setup is finished. enter leaves
#   screen.sh --until-error   the same, but also ends when a step fails
#   screen.sh --pid N     until process N ends
#   screen.sh --line      one line for other programs: state|step|steps|what|error
set -uo pipefail
state=${OLDTOP_STATE:-/var/lib/oldtop}
conf=${OLDTOP_BOX_CONF:-/etc/oldtop/box.conf}
# shellcheck source=/dev/null
. "$(cd "$(dirname "$0")/.." && pwd)/lib/common.sh"
# shellcheck source=/dev/null
. "$(cd "$(dirname "$0")/.." && pwd)/lib/progress.sh"

names=("getting the laptop ready" "connecting to the internet" "installing tools" "installing tailscale")
for a in $(conf_get "$conf" AGENTS claude); do names+=("installing $a"); done
total=${#names[@]}

look() { # sets phase, error, finished
  phase=$(cat "$state/setup-phase" 2>/dev/null); [[ $phase =~ ^[0-9]+$ ]] || phase=1
  if [ "$phase" -gt "$total" ]; then phase=$total; fi
  if [ "$phase" -lt 1 ]; then phase=1; fi
  error=$(head -n 1 "$state/setup-error" 2>/dev/null | tr -cd '[:print:]')
  finished=no; if [ -f "$state/setup-done" ]; then finished=yes; phase=$total; error=''; fi
}

if [ "${1:-}" = --line ]; then
  look
  s=working; [ -z "$error" ] || s=waiting; [ $finished = no ] || s=finished
  printf '%s|%s|%s|%s|%s\n' "$s" "$phase" "$total" "${names[phase - 1]}" "$error"
  exit 0
fi

pid=''; [ "${1:-}" != --pid ] || pid=${2:-}
stop_on_error=no; [ "${1:-}" != --until-error ] || stop_on_error=yes
over() {
  if [ $stop_on_error = yes ] && [ -s "$state/setup-error" ]; then return 0; fi
  if [ -n "$pid" ]; then ! kill -0 "$pid" 2>/dev/null; else [ -f "$state/setup-done" ]; fi
}
over && exit 0

if [ "$(tty)" = /dev/tty1 ] && [ "$(id -u)" = 0 ]; then
  # keep start messages and the screen saver away from this screen
  kill -s RTMIN+21 1; dmesg -n 3 2>/dev/null
  setterm --blank 0 2>/dev/null
  rest=1; [ ! -f /etc/default/grub.d/91-oldtop-screen.cfg ] || rest=0
  trap 'setterm --blank $rest --blank poke 2>/dev/null' EXIT
fi
printf '\033[2J\033[?25l'
restore() { printf '\033[?25h\033[0m'; }
trap 'restore; exit 130' INT TERM

spin='|/-+' n=0 last=0 since=$SECONDS
line() { printf '  %s\033[K\n' "$*"; }
# a low screen has no room for it
rows=$(stty size 2>/dev/null | cut -d' ' -f1); art=''
if [ "${rows:-0}" -ge 30 ]; then art=$(brand_art | sed 's/^/  /'); fi
draw() {
  local i c
  look
  if [ "$phase" != "$last" ]; then last=$phase; since=$SECONDS; fi
  printf '\033[H\033[K\n'
  if [ -n "$art" ]; then while IFS= read -r c; do printf '%s\033[K\n' "$c"; done <<<"$art"; line; line; fi
  if [ $finished = yes ]; then line "your box is set up"; else line "your laptop is setting itself up"; fi
  if [ -z "$art" ]; then line "oldtop, a product of mashlabs.si"; fi
  line
  if [ $finished = yes ]; then line "$(bar 100)"; else line "$(bar $(( (phase - 1) * 100 / total )))"; fi
  line
  for ((i = 1; i <= total; i++)); do
    if [ "$i" -lt "$phase" ] || [ $finished = yes ]; then line "$(green ' ok ') ${names[i - 1]}"
    elif [ "$i" -gt "$phase" ]; then line "  .  ${names[i - 1]}"
    elif [ -n "$error" ]; then line " --  ${names[i - 1]}"
    else c=${spin:n % 4:1}; line "  $c  ${names[i - 1]}   $(clock $((SECONDS - since)))"; fi
  done
  line
  if [ $finished = yes ]; then
    if [ "$(conf_get "$conf" SSH_KEY)" = none ]; then line "now log in. a short guide helps you with the rest."
    else line "done here. go on with the setup page on your other computer. you don't have to log in on this laptop."; fi
  elif [ -n "$error" ]; then
    line "$error"
    line "it tries again by itself, every minute."
    [ -n "$pid" ] || line "to fix it now: press enter and log in. the guide helps you."
  else
    line "nothing to do for you. how long it takes depends on your internet."
    line "leave the charger in. you can close the lid."
  fi
  if [ -z "$pid" ] && have ip; then
    c=$(ip -4 route get 192.0.2.1 2>/dev/null | sed -n 's/.* src \([0-9.]*\).*/\1/p')
    line; line "address on this network: ${c:-none yet}"
  fi
  printf '\033[J'
}
while ! over; do
  draw; n=$((n + 1))
  key=''
  if [ -n "$pid" ]; then sleep 1
  elif IFS= read -rs -t 1 -n 1 key; then [ -n "$key" ] || { restore; echo; exit 0; }
  elif [ $? -le 128 ]; then sleep 1; fi
done
draw; restore; echo
