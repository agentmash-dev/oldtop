#!/usr/bin/env bash
# stops charging at 80%, which is easier on a battery that is always plugged in.
#   on      set the limit. runs at every start, because some laptops forget it
#   off     charge to 100% again
#   status  one line for each battery: its name, then what it does
# not every laptop lets linux do this. then the status is "none".
set -uo pipefail
max=80 from=75
put() { [ -w "$1" ] && printf '%s\n' "$2" 2>/dev/null > "$1"; }
val() { cat "$1" 2>/dev/null; }

for b in "${SYS_POWER:-/sys/class/power_supply}"/BAT*; do
  [ -d "$b" ] || continue
  start=$b/charge_control_start_threshold end=$b/charge_control_end_threshold types=$b/charge_types
  # most laptops take a number. some lenovo and samsung ones only have a "long life" switch, which stops somewhere from 60 to 80%
  if [ -e "$end" ]; then kind=number
  elif grep -qs Long_Life "$types"; then kind=switch
  else kind=none; fi
  now=$(val "$end"); [[ $now =~ ^[0-9]+$ ]] || now=0
  case ${1:-}:$kind in
    on:number)
      # a lower limit that someone chose stays
      if [ "$now" -eq 0 ] || [ "$now" -gt $max ]; then put "$start" $from; put "$end" $max; fi
      # dell only looks at the numbers in this mode
      if grep -qs Custom "$types"; then put "$types" Custom; fi ;;
    on:switch) put "$types" Long_Life ;;
    off:number) if [ "$now" -eq $max ]; then put "$end" 100; put "$start" 0; fi ;;
    off:switch) put "$types" Standard ;;
    status:number)
      if grep -qs Custom "$types" && ! grep -q '\[Custom\]' "$types"; then now=0; fi
      if [ "$now" -ge 1 ] && [ "$now" -le $max ]; then echo "${b##*/} $now"; else echo "${b##*/} full"; fi ;;
    status:switch) if grep -q '\[Long_Life\]' "$types"; then echo "${b##*/} long"; else echo "${b##*/} full"; fi ;;
    status:none) echo "${b##*/} none" ;;
    on:none|off:none) ;;
    *) echo "usage: battery.sh on|off|status" >&2; exit 2 ;;
  esac
done
exit 0
