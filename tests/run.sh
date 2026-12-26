#!/usr/bin/env bash
# quick tests. no root, no network, no real drives. the full install test is tests/vm/run.sh
cd "$(dirname "$0")" || exit 1
rc=0
for t in *.test.sh; do bash "$t" || rc=1; done
exit $rc
