#!/bin/sh
set -eu
[ "${CI_BRANCH:-}" = ios-companion-dev ] && exit 0
exec sh "$(dirname -- "$0")/../tests/run_probes.sh"
