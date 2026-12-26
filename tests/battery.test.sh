#!/usr/bin/env bash
# shellcheck disable=SC1091
# the 80% charge limit, with pretend batteries
. "$(dirname "$0")/lib.sh"
export SYS_POWER=$T/power
run() { bash "$ROOT/scripts/box/battery.sh" "$1" 2>&1; }
new() { rm -rf "$SYS_POWER"; mkdir -p "$SYS_POWER/BAT0" "$SYS_POWER/AC"; }
file() { printf '%s\n' "$2" > "$SYS_POWER/BAT0/$1"; }
read_file() { cat "$SYS_POWER/BAT0/$1"; }
end=charge_control_end_threshold start=charge_control_start_threshold

mkdir -p "$SYS_POWER"
is "no battery at all" "" "$(run on; run status)"

new
is "a laptop that can't is left alone" "BAT0 none" "$(run on; run status)"
is "and gets no new files" "" "$(ls "$SYS_POWER/BAT0")"

new; file $end 100; file $start 0
is "not limited yet" "BAT0 full" "$(run status)"
is "limited" "BAT0 80" "$(run on; run status)"
is "starts again at" 75 "$(read_file $start)"
is "off again" "BAT0 full" "$(run off; run status)"

new; file $end 100
is "only an end limit" "BAT0 80" "$(run on; run status)"

new; file $end 60
is "a lower limit stays" "BAT0 60" "$(run on; run status)"
is "also when oldtop goes" "BAT0 60" "$(run off; run status)"

new; file charge_types "Fast [Standard] Long_Life"
is "a switch that is off" "BAT0 full" "$(run status)"
run on
is "the switch is turned on" Long_Life "$(read_file charge_types)"
file charge_types "Fast Standard [Long_Life]"
is "a switch that is on" "BAT0 long" "$(run status)"

new; file $end 80; file $start 75; file charge_types "Trickle [Adaptive] Custom"
is "dell ignores the numbers in other modes" "BAT0 full" "$(run status)"
run on
is "so the mode is set" Custom "$(read_file charge_types)"

new; file $end 100; mkdir "$SYS_POWER/BAT1"; echo 100 > "$SYS_POWER/BAT1/$end"
is "two batteries" "BAT0 80 BAT1 80" "$(run on; run status | tr '\n' ' ' | sed 's/ $//')"
has "no other words" usage "$(run please)"
finish
