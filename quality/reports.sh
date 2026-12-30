#!/bin/bash
set -euo pipefail

reports=build/DerivedData/Build
bundle="$reports/Products/Debug/CaptureTests.xctest/Contents/MacOS/CaptureTests"
profiles=("$reports"/ProfileData/*/Coverage.profdata)
[[ ${#profiles[@]} == 1 && -s "${profiles[0]}" ]] || { echo 'Не найден однозначный профиль Xcode' >&2; exit 1; }
xcrun llvm-cov export -format=lcov -instr-profile "${profiles[0]}" "$bundle" "$PWD/Native/Sources" \
    | sed 's|^SF:.*/Native/Sources/|SF:Native/Sources/|' > build/swift.info
uv run --locked coverage lcov -q -o build/python.info
uv run --locked coverage xml -q -o build/coverage.xml

# Diff-cover ignores missing files. Require coverage data for every source instead.
for file in Native/Sources/*/*.swift Native/build.py; do
    grep -Fxq "SF:$file" build/swift.info build/python.info || {
        echo "В отчёте покрытия отсутствует $file" >&2
        exit 1
    }
done
