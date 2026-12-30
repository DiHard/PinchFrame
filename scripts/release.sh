#!/bin/bash
# Проверяет код из main, собирает версию и кладёт её черновиком на страницу Releases.
# Порядок выпуска: docs/release.md.
set -euo pipefail

# По этому сертификату macOS узнаёт приложение и после обновления не спрашивает
# разрешения заново. Другой сертификат сборка отклонит.
certificate=000C23B2273F5D9E344B813D9819714717D7A7D6

git fetch --quiet --tags origin main
commit=$(git rev-parse HEAD)
if [[ "$commit" != "$(git rev-parse origin/main)" || -n "$(git status --porcelain)" ]]; then
    echo "Здесь не тот код, что в main на GitHub: обнови копию проекта и убери местные правки" >&2
    exit 1
fi

version=$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' Native/PinchFrame.xcodeproj/project.pbxproj | sort -u)
tag="v$version"
notes="release-notes/$tag.md"
title=$(sed -n '1s/^# //p' "$notes")
draft=$(gh release list --limit 1000 --json tagName,isDraft --jq ".[] | select(.tagName == \"$tag\") | .isDraft")
if [[ "$draft" == false ]]; then
    echo "Версия $version уже выпущена, подними номер" >&2
    exit 1
fi

# В main лежит этот же коммит, и сравнение с ним не нашло бы ни новых повторов, ни новых строк
# без тестов. Поэтому код сравнивается с прошлой версией.
previous=$(git describe --tags --abbrev=0)
make check BASE="$previous"
PINCHFRAME_SIGN_IDENTITY="$certificate" PINCHFRAME_SIGN_CERT_HASH="$certificate" python3 -B Native/build.py
uv run --locked --only-group release dmgbuild -s Native/Installer/dmg.json PinchFrame build/PinchFrame.dmg
# Образ приложение распаковать не умеет, поэтому обновляется из этого архива.
rm -f build/PinchFrame.aar
aa archive -d Native -subdir PinchFrame.app -exclude-field uid,gid,xat -o build/PinchFrame.aar

if [[ "$draft" == true ]]; then
    gh release delete "$tag" --yes
fi
tail -n +3 "$notes" |
    gh release create "$tag" build/PinchFrame.dmg build/PinchFrame.aar --draft --target "$commit" --title "$title" --notes-file -
