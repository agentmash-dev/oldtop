#!/usr/bin/env bash
# checks the box and says how to fix what is wrong. works on the box and from your computer.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "$here/lib/common.sh"
if on_box; then exec sudo /usr/local/bin/oldtop doctor "$@"; fi
# shellcheck source=/dev/null
. "$here/lib/remote.sh"
brand
box_run sudo oldtop doctor
