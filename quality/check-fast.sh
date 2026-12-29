#!/bin/bash
set -euo pipefail

swift_files=()
python_files=()
mkdir -p build
git diff --name-only -z --diff-filter=d HEAD -- Native > build/changed-files
git ls-files --others --exclude-standard -z -- Native >> build/changed-files
while IFS= read -r -d '' path; do
    case "$path" in
        Native/Sources/*.swift|Native/Tests/*.swift) swift_files+=("$path") ;;
        Native/*.py|Native/*.pyi) python_files+=("$path") ;;
    esac
done < build/changed-files

if (( ${#swift_files[@]} )); then
    swift format lint --strict "${swift_files[@]}"
    swiftlint lint --quiet --strict --cache-path build/swiftlint \
        --baseline .swiftlint-baseline.json "${swift_files[@]}"
fi
if (( ${#python_files[@]} )); then
    uv run --locked ruff format --check --force-exclude -q "${python_files[@]}"
    uv run --locked ruff check --force-exclude -q "${python_files[@]}"
fi
