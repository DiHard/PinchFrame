#!/bin/bash
# CI and local checks use the same release archives for Apple silicon.
set -euo pipefail
mkdir -p build/tools build/bin

install_tool() {
    local tool=$1 release=$2 digest=$3 archive="build/tools/$1.${2##*.}"
    shift 3
    if [[ ! -e "$archive" ]]; then
        curl -fsSL --retry 3 "https://github.com/$release" -o "$archive.part"
        mv "$archive.part" "$archive"
    fi
    printf '%s  %s\n' "$digest" "$archive" | shasum -a 256 -c - >/dev/null
    case "$archive" in
        *.zip) unzip -oq "$archive" "$tool" "$@" -d build/bin ;;
        *.gz) tar -xzf "$archive" -C build/bin "$tool" ;;
    esac
}

case "$1" in
    swift)
        install_tool swiftlint realm/SwiftLint/releases/download/0.65.1/portable_swiftlint.zip \
            c1e429b0599cf1b516f369a2d9ec04eaf0e436f3c12b637df8851fa52ff694d0
        install_tool periphery peripheryapp/periphery/releases/download/3.8.0/periphery-3.8.0.zip \
            07d4e286e31dd79164df39097e0b59f533c94badbe18158464a455ea88a166d7 libIndexStore.dylib
        install_tool muter muter-mutation-testing/muter/releases/download/17/muter-17-macos-universal.tar.gz \
            77d8fd147fadb25d838e8673cfc78747bf6f17c1b73727197b77c20e3ab54210
        ;;
    git)
        if [[ $(gitleaks version 2>/dev/null || true) != 8.30.1 ]]; then
            install_tool gitleaks gitleaks/gitleaks/releases/download/v8.30.1/gitleaks_8.30.1_darwin_arm64.tar.gz \
                b40ab0ae55c505963e365f271a8d3846efbc170aa17f2607f13df610a9aeb6a5
        fi
        if [[ $(actionlint -version 2>/dev/null | head -1 || true) != 1.7.12 ]]; then
            install_tool actionlint rhysd/actionlint/releases/download/v1.7.12/actionlint_1.7.12_darwin_arm64.tar.gz \
                aba9ced2dee8d27fecca3dc7feb1a7f9a52caefa1eb46f3271ea66b6e0e6953f
        fi
        ;;
    *) exit 2 ;;
esac
