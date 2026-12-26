#!/usr/bin/env bash
# the progress screen, with made-up states
# shellcheck disable=SC1091
. "$(dirname "$0")/lib.sh"
export OLDTOP_STATE=$T/state OLDTOP_BOX_CONF=$T/box.conf NO_COLOR=1
mkdir "$OLDTOP_STATE"; echo 'AGENTS=claude codex' > "$OLDTOP_BOX_CONF"
S=$ROOT/scripts/box/screen.sh
is "before anything" "working|1|6|getting the laptop ready|" "$("$S" --line)"
echo 5 > "$OLDTOP_STATE/setup-phase"
is "in the middle" "working|5|6|installing claude|" "$("$S" --line)"
echo "no internet yet. trying again in a minute" > "$OLDTOP_STATE/setup-error"
is "waiting" "waiting|5|6|installing claude|no internet yet. trying again in a minute" "$("$S" --line)"
is "the guide comes back when a step fails" "" "$("$S" --until-error)"
rm "$OLDTOP_STATE/setup-error"
sleep 3 & o=$("$S" --pid $!)
has "the bar" "[##########################..............]  66%" "$o"
has "done steps" "ok  installing tailscale" "$o"
has "steps to come" ".  installing codex" "$o"
echo junk > "$OLDTOP_STATE/setup-phase"; is "junk is not a problem" "working|1|6|getting the laptop ready|" "$("$S" --line)"
echo 99 > "$OLDTOP_STATE/setup-phase"; is "too far is not a problem" "working|6|6|installing codex|" "$("$S" --line)"
touch "$OLDTOP_STATE/setup-done"
is "finished" "finished|6|6|installing codex|" "$("$S" --line)"
is "finished: login comes at once" "" "$("$S")"
finish
