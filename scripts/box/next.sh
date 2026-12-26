#!/usr/bin/env bash
# the guide after login. finds the next thing that is missing and helps with only that one.
# safe to run at any time: sudo oldtop next
set -uo pipefail
S=/opt/oldtop/scripts
state=/var/lib/oldtop
# shellcheck source=/dev/null
. $S/lib/common.sh
[ -t 0 ] && [ -t 1 ] || die "run this in a terminal"
trap 'echo; say "stopped. go on later with: sudo oldtop next"; exit 130' INT
agents=$(conf_get /etc/oldtop/box.conf AGENTS claude)

internet()  { curl -fsS -m 8 -o /dev/null http://connectivity-check.ubuntu.com/ 2>/dev/null; }
ts_done()   { [ -f $state/tailscale-skipped ] || [ -n "$(tailscale ip -4 2>/dev/null)" ]; }
signed_in() { runuser -l agent -c "$S/box/agent.sh $1 signed-in" >/dev/null 2>&1; }
by_token()  { runuser -l agent -c "$S/box/agent.sh $1 by-token" >/dev/null 2>&1; }
skipped=' '
page() { printf '\033[2J\033[H'; brand; printf '  %s\n\n' "$1"; shift; for l in "$@"; do say "  $l"; done; echo; }

# enter goes on. nobody has to know what to type.
choose() { # what enter does, what s does. returns 1 for s
  local k
  while :; do
    printf '  enter: %s     s: %s     q: later   ' "$1" "$2"
    IFS= read -r k || exit 0
    case $k in '') echo; return 0 ;; s|S) return 1 ;; q|Q) say "  go on later with: sudo oldtop next"; exit 0 ;; esac
  done
}

while [ ! -f $state/setup-done ]; do
  if [ -s $state/setup-error ]; then
    if internet; then
      page "one step did not work yet" "$(head -n 1 $state/setup-error)" "" "the last lines it wrote:"
      journalctl -u oldtop-setup.service -n 8 -o cat --no-pager 2>/dev/null | cut -c1-150 | sed 's/^/    /'; echo
      choose "try again now" "leave it, it tries again by itself" || { say "  go on later with: sudo oldtop next"; exit 0; }
    else
      page "this laptop has no internet yet" "maybe the wifi password was wrong, or this is another place."
      if choose "add a wifi network" "try again as it is"; then $S/box/oldtop add-wifi || true; fi
    fi
    rm -f $state/setup-error; systemctl --no-block restart oldtop-setup.service
  fi
  $S/box/screen.sh --until-error
  # no result yet, so enter was pressed there
  if [ ! -f $state/setup-done ] && ! [ -s $state/setup-error ]; then say "  go on later with: sudo oldtop next"; exit 0; fi
done

left=()
ts_done || left+=(tailscale)
for a in $agents; do signed_in "$a" && ! agent_asks "$a" || left+=("$a"); done
n=0
for what in ${left[@]+"${left[@]}"}; do
  n=$((n + 1))
  where="step $n of ${#left[@]}"
  if [ "$what" = tailscale ]; then
    until ts_done; do
      page "$where: tailscale" "it gives this box an address that never changes, so you can reach it from anywhere." \
        "you need a free account. have your phone ready." "use the same account on your phone and computer."
      if choose "show the link" "go without tailscale"; then printf "\033[2J\033[H"; $S/box/oldtop tailscale || { say "  that did not work."; choose "try again" "leave it for now" || break; }
      else $S/box/oldtop tailscale --skip; fi
    done
    continue
  fi
  # set up from another computer: its page can open the link and paste the code, so nobody types it here
  easy=()
  if [ "$(conf_get /etc/oldtop/box.conf SSH_KEY)" != none ]; then
    easy=("easiest: press \"sign in\" on the setup page on your computer, and then enter here." "to do it on this screen instead, just press enter." "")
  fi
  until signed_in "$what"; do
    page "$where: sign in to $what" ${easy[@]+"${easy[@]}"} "you get a link. open it on your phone or computer and sign in with your own account." \
      "if it gives you a code, type it here."
    choose "go on" "leave it for now" || { skipped="$skipped$what "; break; }
    if signed_in "$what"; then break; fi
    $S/box/oldtop login "$what" || say "  that did not work. the next try gets a new link."
  done
  case $skipped in *" $what "*) continue ;; esac
  if [ "$what" = codex ]; then
    page "$where: codex on your phone" "openai calls this experimental. it may not work with a linux box yet."
    if choose "get a code for the phone" "leave it for now"; then $S/box/oldtop pair codex || true; printf '  enter: go on '; read -r _; fi
    continue
  fi
  say "  starting $what"
  for _ in $(seq 20); do agent_asks "$what" && break; sleep 1; done
  while agent_asks "$what"; do
    page "$where: $what has a question for you" "read it, and say yes if you agree." "this guide comes back by itself after the last question."
    choose "show the question" "leave it for now" || { skipped="$skipped$what "; break; }
    # go back to the guide once nothing is asked for a few seconds
    ( quiet=0; while [ $quiet -lt 4 ]; do sleep 1; if agent_asks "$what"; then quiet=0; else quiet=$((quiet + 1)); fi; done
      runuser -l agent -c "tmux -L oldtop-$what detach-client -s $what" >/dev/null 2>&1 ) &
    back=$!
    $S/box/oldtop attach "$what" || true
    kill $back 2>/dev/null; wait $back 2>/dev/null
  done
done

if [ "$skipped" != ' ' ]; then page "almost done" "still open:$skipped" "go on later with: sudo oldtop next"; exit 0; fi
touch $state/guide-done
page "all done. your box is ready."
for a in $agents; do
  if [ "$a" = claude ] && ! by_token claude; then say "  on your phone: open the claude app, tap code, pick \"$(hostname)\" and ask: what machine are you on?"
  else runuser -l agent -c "$S/box/agent.sh $a help" | sed 's/^/  /'; fi
done
if [ ! -f $state/tailscale-skipped ]; then
  say; say "  one tip: turn off key expiry for \"$(hostname)\" at https://login.tailscale.com/admin/machines"
  say "  or it drops off the network when the key runs out."
fi
say; say "  is something wrong later? run: sudo oldtop doctor"; say
