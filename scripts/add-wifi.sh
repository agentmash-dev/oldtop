#!/usr/bin/env bash
# saves one more wifi network on the box. a person types the password.
set -euo pipefail
here=$(cd "$(dirname "$0")" && pwd)
# shellcheck source=/dev/null
. "$here/lib/common.sh"
if on_box; then exec sudo /usr/local/bin/oldtop add-wifi "$@"; fi
# shellcheck source=/dev/null
. "$here/lib/remote.sh"
require_human
box_run sudo oldtop add-wifi
