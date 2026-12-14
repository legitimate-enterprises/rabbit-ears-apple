#!/usr/bin/env bash
# Usage: run-unit-tests.sh ios|tvos
# Runs that stack's unit suite on the first available simulator of its family
# (iPhone or Apple TV), booted headless. The bundle is compiled first, so a
# machine without a usable runtime still checks that it builds.
set -euo pipefail

case "${1:-}" in
ios)
    platform=iOS device="iPhone" pattern='^ +iPhone[^(]*\(([0-9A-F-]{36})\).*' pick=(head -1) ;;
tvos)
    # Devices are listed by runtime, oldest first; the newest is taken, since
    # an older one installed as a duplicate disk image is remounted under a
    # booted simulator, which shuts it down mid-run.
    platform=tvOS device="Apple TV" pattern='^ +Apple TV.*\(([0-9A-F-]{36})\).*' pick=(tail -1) ;;
*)
    echo "usage: $0 ios|tvos" >&2
    exit 64 ;;
esac
cd "$(dirname "$0")/../../$1"

# The runner keeps a backtrace of every error thrown for the life of the process.
export TEST_RUNNER_SWT_SWIFT_ERROR_BACKTRACING_ENABLED=0

XCODEBUILD=(xcodebuild -project RabbitEars.xcodeproj -scheme RabbitEars -derivedDataPath build)

# A generic destination builds every architecture; the tests run on this Mac's.
"${XCODEBUILD[@]}" -destination "generic/platform=$platform Simulator" build-for-testing -only-testing:RabbitEarsTests \
    ARCHS="$(uname -m)"

# simctl can take minutes to answer the first time, and never answers when
# CoreSimulator is older than Xcode.
udid="$(
    perl -e 'alarm shift; exec @ARGV' 300 xcrun simctl list devices available "$device" |
        sed -nE "s/$pattern/\\1/p" | "${pick[@]}"
)" || true
[ -n "$udid" ] || {
    echo "no usable $device simulator: test bundle compiled, tests not run" >&2
    exit 1
}

# xcodebuild gives up on a simulator still in its first boot, so it is booted
# here first; one this script boots is shut down again on exit. It boots after
# the build: on a small machine a first boot stalls a build beside it for
# longer than the boot takes.
if [[ "$(xcrun simctl list devices)" != *"$udid) (Booted)"* ]]; then
    trap 'xcrun simctl shutdown "$udid" >/dev/null 2>&1 || true' EXIT
    trap 'exit 130' INT
    trap 'exit 143' TERM
fi
perl -e 'alarm shift; exec @ARGV' 600 xcrun simctl bootstatus "$udid" -b || {
    echo "$device simulator $udid did not finish booting within 600s" >&2
    exit 1
}

# A hung test fails by name. The allowance covers the slowest, the large
# action batch, on a slow runner; XCTest rounds it up to whole minutes.
"${XCODEBUILD[@]}" -destination "id=$udid" test-without-building -only-testing:RabbitEarsTests \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 300
