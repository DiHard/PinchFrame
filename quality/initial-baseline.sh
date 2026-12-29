#!/bin/bash
set -euo pipefail

# The standard guard skips files absent from the base, so it would accept a new exclusion list.
base=$1
shift
for file in "$@"; do
    if [[ -f "$file" ]] && ! git cat-file -e "$base:$file" 2>/dev/null; then
        echo "Новый файл исключений требует согласования: $file" >&2
        exit 1
    fi
done
