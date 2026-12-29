#!/bin/bash
set -euo pipefail

# Muter 17 puts every variant into one source file and selects it by environment.
# Compile once per isolated run, then let the test process inherit that environment.
bundle=DerivedData/Build/Products/Debug/CaptureTests.xctest
if [[ ! -x "$bundle/Contents/MacOS/CaptureTests" ]]; then
    xcodebuild -project PinchFrame.xcodeproj -scheme PinchFrame -configuration Debug \
        -destination 'platform=macOS,arch=arm64' -derivedDataPath DerivedData \
        -quiet CODE_SIGN_IDENTITY=- build-for-testing
fi
exec xcrun xctest "$PWD/$bundle"
