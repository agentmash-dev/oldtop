#!/usr/bin/env bash
# one agent, one action, as the agent user:  agent.sh <name> install|installed|signed-in|by-token|token|login|run|pair|help
set -euo pipefail
name=${1:-}; action=${2:-}
[[ $name =~ ^[a-z][a-z0-9]*$ ]] || { echo "bad agent name" >&2; exit 2; }
file=$(cd "$(dirname "$0")" && pwd)/agents/$name.sh
[ -f "$file" ] || { echo "no agent called \"$name\"" >&2; exit 2; }
[ "$(id -un)" = agent ] || { echo "run this as the agent user" >&2; exit 2; }
export PATH="$HOME/.local/bin:$PATH"
cd "$HOME/work"
agent_by_token() { return 1; }
agent_token() { echo "$name can't be signed in with a token"; return 1; }
# shellcheck source=/dev/null
. "$file"
case $action in
  install) if agent_installed; then echo "$name is already installed"; else agent_install; agent_installed; fi ;;
  installed) agent_installed ;;
  signed-in) agent_signed_in ;;
  by-token) agent_by_token ;;
  token) agent_token ;;
  login) agent_login ;;
  run) agent_run ;;
  pair) agent_pair ;;
  help) agent_phone_help ;;
  *) echo "unknown action" >&2; exit 2 ;;
esac
