#!/usr/bin/env bash
# keeps one agent running. it can stop after long network outages, and this starts it again.
name=$1
dir=$(cd "$(dirname "$0")" && pwd)
wait=10
while :; do
  if ! "$dir/agent.sh" "$name" installed 2>/dev/null; then
    echo "$name is not installed. trying again in 5 minutes"
    "$dir/agent.sh" "$name" install || sleep 300
    continue
  fi
  if ! "$dir/agent.sh" "$name" signed-in >/dev/null 2>&1; then
    echo "$name is waiting for you to sign in: sudo oldtop login $name"
    sleep 20
    continue
  fi
  started=$(date +%s)
  "$dir/agent.sh" "$name" run
  code=$?
  # ran for a while: start fast again. fails right away: slow down, up to 2 minutes
  if [ $(( $(date +%s) - started )) -gt 300 ]; then wait=10; fi
  echo "$(date '+%F %T') $name stopped (code $code). starting again in $wait seconds"
  sleep $wait
  wait=$(( wait * 2 > 120 ? 120 : wait * 2 ))
done
