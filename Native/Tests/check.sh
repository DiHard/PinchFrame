#!/bin/sh
set -eu

test_directory=$(CDPATH= cd "$(dirname "$0")" && pwd)
sources="$test_directory/../Sources"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/pinchframe-tests.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

xcrun swiftc -warnings-as-errors -swift-version 6 -target arm64-apple-macosx15.0 -module-cache-path "$scratch/modules" \
    "$sources/SelectionGeometry.swift" "$sources/Annotation.swift" "$sources/ScreenCapture.swift" \
    "$test_directory/CaptureChecks.swift" -o "$scratch/checks"
"$scratch/checks"
