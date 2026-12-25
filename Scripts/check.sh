#!/bin/bash
set -euo pipefail
cd "$(dirname "$0")/.."
python3 Scripts/check-strings.py
mkdir -p .build
xcodebuild -version
xcrun simctl list devices available
opts=(-project SolidMailer.xcodeproj -scheme SolidMailer -derivedDataPath .build/Derived -configuration Debug "ARCHS=$(uname -m)")
if [[ ${IOS_CHECK_PHASE:-all} != test ]]; then
    xcodebuild "${opts[@]}" -quiet -destination 'generic/platform=iOS Simulator' 'SWIFT_ACTIVE_COMPILATION_CONDITIONS=DEBUG LOCAL_MAIL_TESTS' build-for-testing
fi
if [[ ${IOS_CHECK_PHASE:-all} == build ]]; then exit 0; fi
if [[ $# == 0 ]]; then set -- phone tablet duo; fi
# Use a private, disposable keychain in the hosted simulator. Never install a
# fixture certificate on the Mac or on a developer's personal simulator.
work=$(mktemp -d)
server=
device=
cleanup() {
    if [[ -n "$server" ]]; then kill "$server" 2>/dev/null || true; fi
    if [[ -n "$device" ]]; then xcrun simctl delete "$device" || true; fi
    rm -rf "$work"
}
trap cleanup EXIT
bash Scripts/Fixtures/certificate.sh "$work"
python3 Scripts/Fixtures/mail.py "$work/server.pem" "$work/server.key" "$work/ready" &
server=$!
for n in {1..50}; do
    if [[ -f "$work/ready" ]]; then break; fi
    sleep .2
done
test -f "$work/ready"
for kind in "$@"; do
    if [[ ! "$kind" =~ ^(phone|tablet|duo)$ ]]; then exit 2; fi
    if [[ -d ".build/$kind.xcresult" ]]; then mv ".build/$kind.xcresult" "$work/old-$kind.xcresult"; fi
    spec=$(python3 Scripts/device.py "$kind")
    read -r model runtime <<< "$spec"
    device=$(xcrun simctl create "solidMailer-$kind-$$" "$model" "$runtime")
    xcrun simctl bootstatus "$device" -b
    if [[ "$kind" == duo ]]; then xcrun simctl ui "$device" appearance dark; fi
    xcrun simctl keychain "$device" add-root-cert "$work/ca.cer"
    xcodebuild "${opts[@]}" -destination "id=$device" -parallel-testing-enabled NO -resultBundlePath "$work/$kind.xcresult" test-without-building || {
        mv "$work/$kind.xcresult" .build/ || true
        exit 1
    }
    mv "$work/$kind.xcresult" .build/
    xcrun simctl delete "$device"
    device=
done
