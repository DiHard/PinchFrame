#!/bin/bash
set -euo pipefail
mkdir -p build
work=$(mktemp -d "$PWD/build/mutations.XXXXXX")
trap 'rm -rf "$work"' EXIT
mkdir "$work/Native"
cp -R Native/Sources Native/Tests Native/PinchFrame.xcodeproj \
    quality/muter.conf.yml quality/mutation-tests.sh "$work/Native/"
report="$PWD/build/mutations.json"
(
    cd "$work/Native"
    # All mutants in the geometry file must run, including uncovered lines.
    muter run --files-to-mutate Sources/Geometry/SelectionGeometry.swift --skip-update-check \
        --skip-coverage --format json --output "$work/report.json"
) > build/muter.log 2>&1 || { tail -30 build/muter.log >&2; exit 1; }
# A missing, empty or interrupted run is a tooling failure. Survivors are reported.
jq -e '
    .totalAppliedMutationOperators > 0 and
    .totalAppliedMutationOperators == ([.fileReports[].appliedOperators[]] | length) and
    all(.fileReports[].appliedOperators[]; .testSuiteOutcome == "passed" or .testSuiteOutcome == "failed")
' "$work/report.json" >/dev/null || { tail -30 build/muter.log >&2; exit 1; }
mv "$work/report.json" "$report"
jq -r '"Muter: обнаружено \(.numberOfKilledMutants) из \(.totalAppliedMutationOperators) → build/mutations.json"' "$report"
