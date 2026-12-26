#!/usr/bin/env bash
# removes oldtop from the box. ubuntu and your files stay. --agent-files also deletes the agent user.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "$here/lib/common.sh"
if on_box; then exec sudo /usr/local/bin/oldtop uninstall "$@"; fi
# shellcheck source=/dev/null
. "$here/lib/remote.sh"
require_human
case ${1:-} in "") box_run sudo oldtop uninstall ;; --agent-files) box_run sudo oldtop uninstall --agent-files ;; *) die "usage: uninstall.sh [--agent-files]" ;; esac
