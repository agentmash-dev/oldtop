# shellcheck shell=bash
# codex. its remote control is marked experimental by openai, and their phone docs only list
# macos and windows hosts. ssh from a phone always works.
# docs: https://learn.chatgpt.com/docs/developer-commands
agent_installed() { command -v codex >/dev/null; }
agent_install()   { curl -fsSL https://chatgpt.com/codex/install.sh | sh; }
agent_signed_in() { codex login status; }
agent_login()     { codex login --device-auth; }
agent_token() { # stdin: an openai api key, or a codex access token from a chatgpt enterprise workspace
  local t
  IFS= read -r t || true
  case $t in
    '') echo "the token is empty"; return 1 ;;
    sk-*) codex login --with-api-key <<<"$t" ;;
    *) codex login --with-access-token <<<"$t" ;;
  esac
}
agent_run() {
  codex remote-control start || return 1
  # it runs in the background, so stay here and watch it
  while sleep 60; do codex app-server daemon version >/dev/null 2>&1 || return 1; done
}
agent_pair() { codex remote-control pair; }
agent_phone_help() {
  echo "codex: try the code from \"sudo oldtop pair codex\" in the chatgpt app. openai calls this experimental."
  echo "if that fails: use an ssh app on the phone, log in as agent, and run: tmux new -A -s codex codex"
}
