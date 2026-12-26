# shellcheck shell=bash
# shared helpers. works with bash 3.2, which is what macos ships.

OLDTOP_ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/../.." && pwd)
OLDTOP_OUT=${OLDTOP_OUT:-$OLDTOP_ROOT/out}
OLDTOP_CONF=${OLDTOP_CONF:-$OLDTOP_OUT/oldtop.conf}

say()  { printf '%s\n' "$*"; }
warn() { printf 'warning: %s\n' "$*" >&2; }
die()  { printf 'error: %s\n' "$*" >&2; exit 1; }
have() { command -v "$1" >/dev/null 2>&1; }

# who makes this. no backslashes in it, because the laptop's login screen would read them as codes
brand_art() {
  cat <<'EOF'
                       __      __         __
.--------.---.-.-----.|  |--. |  |.---.-.|  |--.-----.
|        |  _  |__ --||     | |  ||  _  ||  _  |__ --|
|__|__|__|___._|_____||__|__| |__||___._||_____|_____|

oldtop, a product of mashlabs.si
EOF
}
# only for people. a program that reads the output doesn't get it
brand() { if [ -t 1 ]; then echo; brand_art | sed 's/^/  /'; echo; fi; }

on_box() { [ -d /opt/oldtop ] && [ -f /etc/oldtop/box.conf ]; }

# read one KEY=value from a file. the file is never sourced, so it can't run code.
conf_get() { # file key [default]
  local line
  line=$(grep -E "^$2=" "$1" 2>/dev/null | tail -n 1) || true
  if [ -n "$line" ]; then printf '%s' "${line#*=}"; else printf '%s' "${3:-}"; fi
}

# a json string. json strings are also valid yaml, so this is safe for both.
json_str() {
  local s=$1
  case $s in *[[:cntrl:]]*) die "text with control characters is not supported" ;; esac
  s=${s//\\/\\\\}
  s=${s//\"/\\\"}
  printf '"%s"' "$s"
}

sha256_of() { # file, or - for stdin
  if have sha256sum; then sha256sum "$1" | cut -d' ' -f1
  else shasum -a 256 "$1" | cut -d' ' -f1; fi
}

file_size() { wc -c < "$1" | tr -d ' '; }

human_size() { # bytes, in the decimal units printed on the drive
  awk -v b="$1" 'BEGIN { if (b >= 1e12) printf "%.1f TB", b/1e12; else printf "%.1f GB", b/1e9 }'
}

# coding agents run commands without a person at the keyboard. steps that erase things
# or ask for passwords must stop here. this catches agents we know. it can't catch one that hides
# itself on purpose, so flashing also needs the computer's password, and AGENTS.md forbids it.
started_by_agent() {
  local pid=$$ cmd first second n=0
  [ -z "${CLAUDECODE:-}${CODEX_SANDBOX:-}${CODEX_THREAD_ID:-}${CODEX_CI:-}${GEMINI_CLI:-}${CURSOR_AGENT:-}${OPENCODE:-}" ] || return 0
  while [ "${pid:-0}" -gt 1 ] && [ $n -lt 40 ]; do
    cmd=$(ps -o args= -p "$pid" 2>/dev/null) || break
    read -r first second _ <<<"$cmd"
    case ${first##*/} in node|bun|deno|python*|Python) first=$second ;; esac
    case ${first##*/} in claude|codex|gemini|opencode|goose|aider|cursor-agent|amp|crush) return 0 ;; esac
    pid=$(ps -o ppid= -p "$pid" 2>/dev/null | tr -d ' '); n=$((n + 1))
  done
  return 1
}

require_human() {
  if started_by_agent; then
    die "this step is for a person. open your own terminal and run it there."
  fi
  if ! [ -t 0 ] || ! [ -t 1 ]; then
    die "this step needs a person at a real terminal. open one and run it there."
  fi
}

ask() { # prompt -> stdout
  local reply
  printf '%s' "$1" >/dev/tty
  IFS= read -r reply </dev/tty || return 1
  printf '%s' "$reply"
}

ask_secret() { # prompt -> stdout. nothing is shown while typing
  local reply
  printf '%s' "$1" >/dev/tty
  IFS= read -rs reply </dev/tty || return 1
  printf '\n' >/dev/tty
  printf '%s' "$reply"
}
ask_token() { # prompt -> stdout. terminals often break a long token into lines when it is copied
  local reply more
  printf '%s' "$1" >/dev/tty
  IFS= read -rs reply </dev/tty || return 1
  while [ -n "$reply" ] && IFS= read -rs -t 1 more </dev/tty; do reply=$reply$more; done
  printf '\n' >/dev/tty
  printf '%s' "$reply" | tr -d '[:space:]'
}
token_check() { # agent token
  case $1 in
    claude) [[ $2 =~ ^sk-ant-oat01-[A-Za-z0-9_-]{20,}$ ]] || { echo "that is not a claude token. run \"claude setup-token\" to get one. it starts with sk-ant-oat01-" >&2; return 1; } ;;
    *) [[ $2 =~ ^[A-Za-z0-9._~+/=-]{20,}$ ]] || { echo "that does not look like a token for $1" >&2; return 1; } ;;
  esac
}

# on the box, as root: is this agent waiting for a yes or no? claude asks in different ways, depending on its version.
# answered questions stay on the screen, so only one below claude's own link counts
agent_asks() {
  runuser -l agent -c "tmux -L oldtop-$1 capture-pane -p -t $1" 2>/dev/null | awk '
    { l = tolower($0) }
    l ~ /\[y\/n\]|\(y\/n\)|trust this folder\?|enter to confirm/ { asked = NR }
    l ~ /claude\.ai\/code/ { linked = NR }
    END { exit !(asked > linked) }'
}
