#!/usr/bin/env bash
# A fresh simulator and fixture server prevent UI tests from changing personal sessions or media state.
# The Mac app runs on this Mac, so a Mac run needs a logged-in desktop session and fails without one.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/../.." && pwd)"
platform="${1:-}"
mode="${2:-test}"
case "$platform/$mode" in ios/test|tvos/test|macos/test) ;; *)
    echo "usage: $0 ios|tvos|macos test" >&2; exit 64 ;;
esac
for tool in xcrun xcodebuild xcodegen make jq python3 go ffmpeg ffprobe; do
    command -v "$tool" >/dev/null || { echo "missing required tool: $tool" >&2; exit 1; }
done
case "$platform" in
    ios)
        runtime_platform=iOS
        device=com.apple.CoreSimulator.SimDeviceType.iPhone-16-Pro
        ;;
    tvos)
        runtime_platform=tvOS
        device=com.apple.CoreSimulator.SimDeviceType.Apple-TV-4K-3rd-generation-4K
        ;;
    macos)
        launchctl print "gui/$(id -u)" >/dev/null 2>&1 || {
            echo "The macOS UI test needs a logged-in desktop session; none is running." >&2
            exit 1
        }
        ;;
esac
if [ "$platform" != macos ]; then
    runtime="$(xcrun simctl list runtimes --json | jq -r --arg platform "$runtime_platform" --arg device "$device" '
        [.runtimes[] | select(.isAvailable and .platform == $platform)
        | select((.version | split(".")[0] | tonumber) >= 27)
        | select(any(.supportedDeviceTypes[]; .identifier == $device))]
        | sort_by(.version | split(".") | map(tonumber)) | last | .identifier // empty')"
    if [ -z "$runtime" ]; then
        echo "Install a compatible $runtime_platform 27+ simulator runtime in Xcode before running UI tests." >&2
        exit 1
    fi
fi
run_id="$(date -u +%Y%m%dT%H%M%SZ)-$$"
run_dir="$root/$platform/build/ui-tests/$run_id"
mkdir -p "$run_dir"
simulator=""
cleanup() {
    if [ -n "$simulator" ]; then
        xcrun simctl shutdown "$simulator" >/dev/null 2>&1 || true
        xcrun simctl delete "$simulator" >/dev/null 2>&1 || true
    fi
}
trap cleanup EXIT
trap 'exit 130' INT
trap 'exit 143' TERM
run_logged() {
    local log="$1"
    shift
    if "$@" > "$log" 2>&1; then return 0; else
        local code=$?
        tail -300 "$log" >&2
        echo "Full log: $log" >&2
        return "$code"
    fi
}
echo "Building $platform UI tests; logs: $run_dir"
make --no-print-directory -C "$root/$platform" generate
build=(xcodebuild -project "$root/$platform/RabbitEars.xcodeproj" -scheme RabbitEars
    -configuration Debug -derivedDataPath "$root/$platform/build"
    -only-testing:RabbitEarsUITests -parallel-testing-enabled NO)
if [ "$platform" = macos ]; then
    build_destination=platform=macOS
    test_destination=platform=macOS
else
    # A generic destination builds every architecture; the tests run on this Mac's.
    build_destination="generic/platform=$runtime_platform Simulator"
fi
run_logged "$run_dir/build.log" "${build[@]}" -destination "$build_destination" build-for-testing ARCHS="$(uname -m)"
if [ "$platform" != macos ]; then
    simulator="$(xcrun simctl create "Rabbit Ears UI $platform $run_id" "$device" "$runtime")"
    xcrun simctl boot "$simulator"
    xcrun simctl bootstatus "$simulator" -b > "$run_dir/boot.log" 2>&1
    test_destination="id=$simulator"
fi
if [ "$platform" = ios ]; then
    xcrun simctl status_bar "$simulator" override --time '9:41' --dataNetwork wifi \
        --wifiMode active --wifiBars 3 --batteryState charged --batteryLevel 100
fi
echo "Running $platform critical path with an isolated demo server"
# The Apple TV focus tests open a YouTube video and an artist, which only the server's own test media hold.
fixtures=()
if [ "$platform/$mode" = tvos/test ]; then fixtures=(--fixtures); fi
run_logged "$run_dir/tests.log" "$root/scripts/with-demo-server.py" ${fixtures[@]+"${fixtures[@]}"} -- \
    "${build[@]}" -destination "$test_destination" -resultBundlePath "$run_dir/results.xcresult" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 420 \
    -maximum-test-execution-time-allowance 420 test-without-building
xcrun xcresulttool get test-results summary --path "$run_dir/results.xcresult" > "$run_dir/summary.json"
if ! jq -e '.totalTestCount > 0 and .passedTests == .totalTestCount and .failedTests == 0
    and .skippedTests == 0 and .expectedFailures == 0' "$run_dir/summary.json" >/dev/null; then
    echo "UI suite did not run every test successfully: $run_dir/summary.json" >&2
    exit 1
fi
echo "$platform UI tests passed; results: $run_dir/results.xcresult"
