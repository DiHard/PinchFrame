#!/bin/bash
# Проверяет черновик версии на этом Mac без участия человека.
# Что для этого нужно и на что посмотреть потом: docs/release.md.
set -euo pipefail

installed=/Applications/PinchFrame.app
folder="$PWD/build/release-check"
work="$folder/work"
files="$work/files"
results="$folder/results"
previous="$folder/previous/PinchFrame.app"
temporary=$(getconf DARWIN_USER_TEMP_DIR)
certificate=$(sed -n 's/^certificate=//p' scripts/release.sh)
requirement="=identifier \"io.github.dihard.pinchframe\" and certificate leaf = H\"$certificate\""
version=$(sed -n 's/.*MARKETING_VERSION = \(.*\);/\1/p' Native/PinchFrame.xcodeproj/project.pbxproj | sort -u)
replacing=no
failed=no
stream=

# Меняет установленное приложение местами с другой копией тем же вызовом, что и само обновление:
# в «Программах» ни на миг не бывает пусто, и macOS не забывает про автозапуск.
swap() (
    cd Native
    python3 -B -c '
import sys
from pathlib import Path
from build import install_bundle
install_bundle(Path(sys.argv[1]), Path(sys.argv[2]), replacing=True)
' "$1" "$installed"
)

put_back() {
    pkill -x PinchFrame || true
    if [[ -d "$previous" ]]; then
        swap "$previous"
        rm -rf "$previous"
    fi
    open "$installed"
}

finish() {
    if [[ -n "$stream" ]]; then { kill "$stream" && wait "$stream"; } 2>/dev/null || true; fi
    if [[ $replacing == yes ]]; then
        put_back
        echo "ПРОВЕРКА НЕ ПРОЙДЕНА. В «Программах» снова прежняя версия PinchFrame"
    fi
}

plist() { /usr/libexec/PlistBuddy -c "Print $1" "$installed/Contents/Info.plist"; }

# Черновик виден только владельцу, поэтому его читает gh, а не само приложение.
draft() {
    gh api 'repos/{owner}/{repo}/releases' \
        --jq ".[] | select(.draft and .tag_name == \"v$version\") | $1"
}

download() {
    gh release download "v$version" --dir "$files"
    draft . >"$files/latest.json"
    shasum -a 256 "$files"/PinchFrame.*
}

# Тот же код, что в черновике, но с номером опубликованной версии: обновляется приложение
# только на более новую. Щёлкает в нём ReleaseCheck.swift.
build() {
    local published native="$work/source/Native"
    published=$(gh api 'repos/{owner}/{repo}/releases/latest' --jq .tag_name)
    git archive "$commit" | tar -xf - -C "$work/source"
    sed -i.bak -e "s/MARKETING_VERSION = .*;/MARKETING_VERSION = ${published#v};/" \
        -e 's/WARNINGS_AS_ERRORS = YES/WARNINGS_AS_ERRORS = NO/' \
        "$native/PinchFrame.xcodeproj/project.pbxproj"
    sed -i.bak -e 's/ScreenshotApplication(statusButton: item.button)/ReleaseCheck.shared.application(item.button)/' \
        "$native/Sources/App/PinchFrame.swift"
    cat Native/Tests/ReleaseCheck.swift >>"$native/Sources/App/PinchFrame.swift"
    PINCHFRAME_SIGN_IDENTITY="$certificate" PINCHFRAME_SIGN_CERT_HASH="$certificate" \
        python3 -B "$native/build.py"
}

# Ждёт до 20 секунд, пока команда находит процесс.
wait_while() {
    local left=40
    while "$@" >/dev/null 2>&1; do
        left=$((left - 1))
        if [[ $left == 0 ]]; then return 1; fi
        sleep 0.5
    done
}

# Копия пишет в журнал сама и заканчивает его строкой DONE или FAILED.
run_part() {
    local journal="$results/$1.txt" left=120
    : >"$journal"
    open -n "$installed" --args -check "$1" -results "$results" -files "$files" || return 1
    until grep -Eq ' (DONE$|FAILED:)' "$journal"; do
        left=$((left - 1))
        if [[ $left == 0 ]]; then
            echo "Нет ответа две минуты" >>"$journal"
            break
        fi
        sleep 1
    done
    cat "$journal"
    grep -q ' DONE$' "$journal"
}

check_capture() {
    run_part capture && wait_while pgrep -x PinchFrame && return
    pkill -x PinchFrame
    wait_while pgrep -x PinchFrame
    return 1
}

# Проверочная копия открывает новую и завершается.
new_version_runs() {
    local old pid
    old=$(sed -n 's/.*, pid \([0-9]*\),.*/\1/p' "$results/update.txt")
    wait_while kill -0 "$old" || return 1
    pid=$(pgrep -x PinchFrame) || return 1
    ps -o pid= -o lstart= -o command= -p "$pid" || return 1
    sleep 10
    [[ "$(pgrep -x PinchFrame)" == "$pid" ]]
}

right_version() {
    local number
    number=$(plist CFBundleShortVersionString)
    echo "$number ($(plist CFBundleVersion))"
    [[ "$number" == "$version" ]]
}

same_as_image() {
    hdiutil attach -quiet -nobrowse -readonly -mountpoint "$work/image" "$files/PinchFrame.dmg" || return 1
    local answer=0
    diff -r "$work/image/PinchFrame.app" "$installed" || answer=1
    hdiutil detach -quiet "$work/image" || hdiutil detach -quiet -force "$work/image"
    return $answer
}

no_crashes() {
    local reports
    reports=$(find ~/Library/Logs/DiagnosticReports -name 'PinchFrame*' -newer "$work/start" \
        -print -exec cp {} "$results" \;)
    echo "$reports"
    [[ -z "$reports" ]]
}

check() {
    local name=$1
    shift
    echo "## $name"
    if "$@" 2>&1; then
        echo "ХОРОШО: $name"
    else
        echo "ОШИБКА: $name"
        failed=yes
    fi
}

trap finish EXIT
# Прошлую проверку могли оборвать на середине, тогда прежняя версия осталась в стороне.
if [[ -d "$previous" ]]; then put_back; fi
if [[ ! -d "$installed" ]]; then
    echo "PinchFrame нет в «Программах»" >&2
    exit 1
fi
commit=$(draft .target_commitish)
if [[ -z "$commit" ]]; then
    echo "Черновика версии $version на GitHub нет, сначала выполни make release" >&2
    exit 1
fi

rm -rf "$work" "$results"
mkdir -p "$files" "$work/source" "$work/image" "$results"
build
download

recording=$(find "$temporary" -maxdepth 2 -path '*/PinchFrame-*' -name '*.mp4' -mmin -1 2>/dev/null || true)
if [[ -n "$recording" ]]; then
    echo "PinchFrame записывает видео. Дождись конца записи и запусти проверку снова" >&2
    exit 1
fi

echo "Стояла версия $(plist CFBundleShortVersionString)"
touch "$work/start"
# Экран не должен погаснуть посреди съёмки.
caffeinate -du -w $$ &
/usr/bin/log stream --level info --style compact \
    --predicate 'subsystem == "io.github.dihard.pinchframe"' >"$results/app-log.txt" 2>&1 &
stream=$!

replacing=yes
pkill -x PinchFrame || echo "PinchFrame не был запущен"
wait_while pgrep -x PinchFrame
swap "$work/source/Native/PinchFrame.app"
mkdir -p "$folder/previous"
mv "$work/source/Native/PinchFrame.app" "$previous"

check "снимок и видео" check_capture
check "обновление" run_part update
check "новая версия работает" new_version_runs
check "номер версии" right_version
check "подпись" codesign --verify --deep --strict --verbose=2 -R "$requirement" "$installed"
check "те же файлы, что в образе" same_as_image
check "без падений" no_crashes

echo "## остатки во временной папке"
find "$temporary" -maxdepth 3 \( -name 'PinchFrame-*' -o -name 'NSIRD_PinchFrame*' \) \
    -newer "$work/start" 2>/dev/null || true
echo "## журнал приложения"
cat "$results/app-log.txt"

[[ $failed == no ]] || exit 1
replacing=no
rm -rf "$folder/previous" "$work"
if grep -q 'microphone access: false' "$results/capture.txt"; then
    echo "Голос в видео не проверен: у PinchFrame нет доступа к микрофону"
fi
echo "ПРОВЕРКА ПРОЙДЕНА. В «Программах» PinchFrame $version"
