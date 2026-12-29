#!/bin/bash
# Keep full Xcode diagnostics for failures, including linker and test-runner errors.
set -eu
label=$1
shift
log=$(mktemp "${TMPDIR:-/tmp}/pinchframe.XXXXXX")
trap 'rm -f "$log"' EXIT
if "$@" >"$log" 2>&1; then
    printf '%s ✓\n' "$label"
else
    cat "$log" >&2
    exit 1
fi
