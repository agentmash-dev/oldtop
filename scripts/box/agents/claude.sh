# shellcheck shell=bash
# claude code, reached from the claude app through remote control.
# docs: https://code.claude.com/docs/en/remote-control
agent_installed() { command -v claude >/dev/null; }
agent_install()   { curl -fsSL https://claude.ai/install.sh | bash; }
agent_signed_in() { claude auth status; }
# a token from "claude setup-token" lasts a year, but claude does not let it be used from the phone app.
# it goes into claude's own settings, so every "claude" here is signed in, also over ssh.
settings=$HOME/.claude/settings.json
agent_by_token()  { [ -s "$settings" ] && jq -e '.env.CLAUDE_CODE_OAUTH_TOKEN // empty' "$settings" >/dev/null 2>&1; }
agent_token() { # stdin: the token
  local t out
  IFS= read -r t || true
  [[ $t =~ ^sk-ant-oat01-[A-Za-z0-9_-]+$ ]] || { echo "that is not a token from \"claude setup-token\""; return 1; }
  # through stdin, so it never shows in the process list
  # shellcheck disable=SC2016
  edit_json "$settings" '.env.CLAUDE_CODE_OAUTH_TOKEN = $in' <<<"$t" || return 1
  # without this the first start asks for a sign-in anyway
  edit_json "$HOME/.claude.json" '.hasCompletedOnboarding = true' </dev/null || return 1
  # one tiny question, to see if claude takes it. no answer at all is not the token's fault
  out=$(timeout 120 claude -p "answer with ok" </dev/null 2>&1) && return 0
  if grep -qiE 'not logged in|invalid|expired|/login|401' <<<"$out"; then
    forget_token; echo "claude did not accept the token"; return 1
  fi
}
forget_token() { if agent_by_token; then edit_json "$settings" 'del(.env.CLAUDE_CODE_OAUTH_TOKEN)' </dev/null; fi; }
edit_json() { # file change: $in in the change is the first line of stdin
  local new
  mkdir -p "$(dirname "$1")"; [ -s "$1" ] || echo '{}' > "$1"
  new=$(umask 077; mktemp "$1.XXXXXX") || return 1
  if jq --rawfile raw /dev/stdin "(\$raw | rtrimstr(\"\n\")) as \$in | $2" "$1" > "$new"; then mv "$new" "$1"; else rm -f "$new"; return 1; fi
}
# a token would win over the new sign-in
agent_login()     { claude auth login && forget_token; }
agent_run() {
  if agent_by_token; then claude --name "$(hostname)"; else claude remote-control --name "$(hostname)"; fi
}
agent_pair()      { agent_phone_help; }
agent_phone_help() {
  if agent_by_token; then
    echo "claude is signed in with a token. open it with: sudo oldtop attach claude"
    echo "the claude app on your phone can't reach it that way. for that, sign in: sudo oldtop login claude"
    return
  fi
  echo "claude: open the claude app, tap code, and pick \"$(hostname)\"."
  echo "the first start asks to trust the folder and to turn on remote control. answer with: sudo oldtop attach claude"
}
