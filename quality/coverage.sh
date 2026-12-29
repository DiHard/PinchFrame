#!/bin/bash
set -euo pipefail

base=$(git merge-base "$1" HEAD)
domain=$2
comparison=(--compare-branch="$base" --include-untracked)

uv run --locked diff-cover build/swift.info build/python.info "${comparison[@]}" --fail-under=80 --total-percent-float
uv run --locked diff-cover build/swift.info "${comparison[@]}" --include "$domain" --fail-under=90 --total-percent-float
