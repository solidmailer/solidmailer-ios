#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
Scripts/bootstrap.sh
mkdir -p .build
xcodebuild -version
xcrun simctl list devices available
opts=(-project SolidMailer.xcodeproj -scheme SolidMailer -derivedDataPath .build/Derived -configuration Debug -quiet)
xcodebuild "${opts[@]}" -destination 'generic/platform=iOS Simulator' build-for-testing
for kind in phone tablet duo; do
    id=$(python3 Scripts/device.py "$kind")
    xcodebuild "${opts[@]}" -destination "id=$id" -parallel-testing-enabled NO -resultBundlePath ".build/$kind.xcresult" test-without-building
    xcrun simctl shutdown "$id" || true
done
