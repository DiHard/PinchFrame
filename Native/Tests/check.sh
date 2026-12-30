#!/bin/sh
set -eu

test_directory=$(CDPATH= cd "$(dirname "$0")" && pwd)
sources="$test_directory/../Sources"
scratch=$(mktemp -d "${TMPDIR:-/tmp}/pinchframe-tests.XXXXXX")
trap 'rm -rf "$scratch"' EXIT

xcrun swiftc -warnings-as-errors -swift-version 6 -target arm64-apple-macosx15.0 -module-cache-path "$scratch/modules" \
    "$sources/Geometry/SelectionGeometry.swift" "$sources/Capture/Annotation.swift" "$sources/Capture/ScreenCapture.swift" \
    "$test_directory/CaptureChecks.swift" -o "$scratch/checks"
"$scratch/checks"
