#!/bin/bash
set -euo pipefail

if [[ "${SUMI_DEVICE_TESTS:-}" != 1 ]]; then
    echo "Real display capture requires a dedicated test account. Read docs/DeviceTests.md first." >&2
    exit 2
fi

cd "$(dirname "$0")/.."
trap 'xcodegen generate --spec project.yml' EXIT
xcodegen generate --spec device.yml
xcodebuild test -project Sumi.xcodeproj -scheme SumiDevice \
    -configuration Debug -destination 'platform=macOS' \
    -derivedDataPath .build/device -parallel-testing-enabled NO \
    -only-testing:SumiDeviceTests
