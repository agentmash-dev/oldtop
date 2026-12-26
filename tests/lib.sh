# shellcheck shell=bash disable=SC2034
# a tiny test helper, so the tests need nothing installed
set -uo pipefail
ROOT=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
T=$(mktemp -d); trap 'rm -rf "$T"' EXIT
passed=0 failed=0
is() { # what want got
  if [ "$2" = "$3" ]; then passed=$((passed + 1))
  else failed=$((failed + 1)); printf 'FAIL %s\n  want: %s\n  got:  %s\n' "$1" "$2" "$3"; fi
}
has() { case $3 in *"$2"*) passed=$((passed + 1)) ;; *) failed=$((failed + 1)); printf 'FAIL %s\n  no "%s" in: %s\n' "$1" "$2" "$3" ;; esac; }
finish() { echo "$(basename "$0"): $passed passed, $failed failed"; [ $failed -eq 0 ]; }
