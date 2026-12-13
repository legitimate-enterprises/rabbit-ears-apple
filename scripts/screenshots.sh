#!/usr/bin/env bash
# Shoots one device's App Store set from the demo server, as the profile of SCREENSHOTS_EMAIL with
# SCREENSHOTS_GUEST_EMAIL's profile joining Watch Together, and writes it to screenshots/<device>/.
#
#   scripts/screenshots.sh iphone|ipad|tv|macos [shots, e.g. 01,05]
#
# Simulators are this script's own, named "Rabbit Ears Screenshots <device>", and keep their sign-in
# between runs, as the Mac app and this script's own API sign-ins do, so runs add no devices to the
# demo. The demo is left as found: the movie's resume position at 2:48 and no Watch Together this run
# opened.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
root="$(cd "$here/.." && pwd)"
device="${1:-}"
only="${2:-}"
case "$device" in
    iphone) platform=ios sim_platform=iOS sim_type=iPhone-17-Pro ;;
    ipad) platform=ios sim_platform=iOS sim_type=iPad-Pro-13-inch-M5-12GB ;;
    tv) platform=tvos sim_platform=tvOS sim_type=Apple-TV-4K-4th-generation-4K ;;
    macos) platform=macos ;;
    *) echo "usage: $0 iphone|ipad|tv|macos [shots]" >&2; exit 64 ;;
esac
missing=()
for name in SCREENSHOTS_SERVER SCREENSHOTS_EMAIL SCREENSHOTS_PASSWORD SCREENSHOTS_GUEST_EMAIL \
    SCREENSHOTS_GUEST_PASSWORD; do
    [ -n "${!name:-}" ] || missing+=("$name")
done
if [ ${#missing[@]} -gt 0 ]; then
    echo "screenshots: ${missing[*]} not set; copy .envrc.local.sample to .envrc.local and fill it in" >&2
    exit 1
fi
for tool in xcrun xcodebuild xcodegen jq curl; do
    command -v "$tool" >/dev/null || { echo "screenshots: missing required tool: $tool" >&2; exit 1; }
done
# XCTest launches the Mac app behind a locked screen but cannot drive it.
if [ "$device" = macos ] &&
    [[ "$(ioreg -n Root -d1 -a | tr -d ' \t\n')" == *'<key>CGSSessionScreenIsLocked</key><true/>'* ]]; then
    echo "screenshots: unlock this Mac's screen first" >&2
    exit 1
fi

# The demo's titles; ids are looked up, never written down.
movie_title="Sprite Fright"
song_title="Monkeys Spinning Monkeys"
resume_ms=168000

api="${SCREENSHOTS_SERVER%/}/api/v2"
# shellcheck disable=SC1091 # Checked on its own.
. "$here/screenshots-api.sh"

host_token="" guest_token="" profile_id="" movie_id="" edition_id="" opened_before=""
open_togethers() { call "$host_token" GET "/watch-together?itemId=$movie_id" | jq -r '.items[].id' | sort; }
put_position() {
    call "$host_token" PUT "/profiles/$profile_id/watch-state/$movie_id" \
        "{\"watched\":false,\"positionMs\":$resume_ms,\"editionId\":\"$edition_id\"}" >/dev/null
}
restore() {
    if [ -n "$movie_id" ] && [ -n "$host_token" ]; then
        for id in $(comm -13 <(printf '%s\n' "$opened_before") <(open_togethers || true)); do
            call "$host_token" DELETE "/watch-together/$id?scope=everyone" >/dev/null || true
        done
        put_position || echo "screenshots: could not restore the resume position" >&2
    fi
}
trap restore EXIT
trap 'exit 130' INT
trap 'exit 143' TERM

# Git-ignored, and kept between runs so each account keeps one device on the server.
host="$(session "$root/build/screenshots/host.token" SCREENSHOTS_EMAIL SCREENSHOTS_PASSWORD)"
host_token="$(jq -r .token <<<"$host")"
guest="$(session "$root/build/screenshots/guest.token" SCREENSHOTS_GUEST_EMAIL SCREENSHOTS_GUEST_PASSWORD)"
guest_token="$(jq -r .token <<<"$guest")"
profile_id="$(jq -r .me.activeProfileId <<<"$host")"
profile="$(jq -r '.me.activeProfileId as $id | .me.profiles[] | select(.id == $id) | .name' <<<"$host")"
guest_name="$(jq -r '.me.activeProfileId as $id | .me.profiles[] | select(.id == $id) | .name' <<<"$guest")"
search() { call "$host_token" GET "/search?q=$(jq -rn --arg q "$1" '$q | @uri')"; }
movie_id="$(search "$movie_title" | jq -r --arg t "$movie_title" \
    'first(.movies[] | select((.metadata.title // .parsedTitle) == $t) | .id) // empty')"
song="$(search "$song_title" | jq -c --arg t "$song_title" 'first(.songs[] | select(.title == $t)) // empty')"
[ -n "$movie_id" ] && [ -n "$song" ] || { echo "screenshots: the demo lacks $movie_title or $song_title" >&2; exit 1; }
edition_id="$(call "$host_token" GET "/items/$movie_id" | jq -r '.editions[0].id')"
opened_before="$(open_togethers)"
put_position

run_dir="$root/$platform/build/screenshots/$device"
rm -rf "$run_dir"
mkdir -p "$run_dir"
run_logged() { # log command...
    local log="$1"
    shift
    if perl -e 'alarm shift; exec @ARGV' 1800 "$@" >"$log" 2>&1; then return 0; else
        local code=$?
        grep -E 'error:|: failed|XCTAssert|Fail' "$log" | tail -40 >&2 || true
        echo "screenshots: $device failed; full log: $log" >&2
        return "$code"
    fi
}

make --no-print-directory -C "$root/$platform" generate
build=(xcodebuild -project "$root/$platform/RabbitEars.xcodeproj" -scheme Screenshots -configuration Debug
    -derivedDataPath "$root/$platform/build" -only-testing:RabbitEarsScreenshots)
if [ "$platform" = macos ]; then
    destination="platform=macOS"
    if grep -q 'requires user authentication' <<<"$(automationmodetool 2>/dev/null || true)"; then
        echo "screenshots: approve the Automation Mode prompt on this Mac when it appears"
    fi
    echo "Building the macOS screenshot run; logs: $run_dir"
    run_logged "$run_dir/build.log" "${build[@]}" -destination "$destination" build-for-testing
else
    echo "Building the $device screenshot run; logs: $run_dir"
    run_logged "$run_dir/build.log" "${build[@]}" -destination "generic/platform=$sim_platform Simulator" \
        build-for-testing ARCHS="$(uname -m)"
    name="Rabbit Ears Screenshots $device"
    udid="$(xcrun simctl list devices -j | jq -r --arg name "$name" \
        'first(.devices[][] | select(.name == $name and .isAvailable) | .udid) // empty')"
    if [ -z "$udid" ]; then
        runtime="$(xcrun simctl list runtimes -j | jq -r --arg platform "$sim_platform" \
            --arg type "com.apple.CoreSimulator.SimDeviceType.$sim_type" '
            [.runtimes[] | select(.isAvailable and .platform == $platform)
            | select(any(.supportedDeviceTypes[]; .identifier == $type))]
            | sort_by(.version | split(".") | map(tonumber)) | last | .identifier // empty')"
        [ -n "$runtime" ] || { echo "screenshots: no $sim_platform runtime runs $sim_type" >&2; exit 1; }
        udid="$(xcrun simctl create "$name" "com.apple.CoreSimulator.SimDeviceType.$sim_type" "$runtime")"
    fi
    xcrun simctl boot "$udid" 2>/dev/null || true
    perl -e 'alarm shift; exec @ARGV' 600 xcrun simctl bootstatus "$udid" -b >/dev/null
    if [ "$platform" = ios ]; then
        xcrun simctl status_bar "$udid" override --time 9:41 --dataNetwork wifi --wifiMode active --wifiBars 3 \
            --cellularMode active --cellularBars 4 --batteryState charged --batteryLevel 100
    fi
    destination="id=$udid"
fi

export TEST_RUNNER_RABBIT_EARS_UI_SERVER="$SCREENSHOTS_SERVER"
export TEST_RUNNER_RABBIT_EARS_UI_EMAIL="$SCREENSHOTS_EMAIL"
export TEST_RUNNER_RABBIT_EARS_UI_PASSWORD="$SCREENSHOTS_PASSWORD"
export TEST_RUNNER_RABBIT_EARS_UI_PROFILE="$profile"
export TEST_RUNNER_RABBIT_EARS_UI_MOVIE="$movie_title"
export TEST_RUNNER_SHOTS_MOVIE_ID="$movie_id"
TEST_RUNNER_SHOTS_SONG="$(jq -r .title <<<"$song")"
TEST_RUNNER_SHOTS_ALBUM="$(jq -r .albumTitle <<<"$song")"
TEST_RUNNER_SHOTS_ARTIST="$(jq -r .artistName <<<"$song")"
export TEST_RUNNER_SHOTS_SONG TEST_RUNNER_SHOTS_ALBUM TEST_RUNNER_SHOTS_ARTIST
export TEST_RUNNER_SHOTS_GUEST="$guest_name"
export TEST_RUNNER_SHOTS_GUEST_TOKEN="$guest_token"
export TEST_RUNNER_SHOTS_ONLY="$only"
TEST_RUNNER_SHOTS_SERVER_NAME="$(curl --fail --silent --show-error --max-time 30 "$api/health" | jq -r .serverName)"
export TEST_RUNNER_SHOTS_SERVER_NAME
echo "Shooting $device"
run_logged "$run_dir/tests.log" "${build[@]}" -destination "$destination" -resultBundlePath "$run_dir/results.xcresult" \
    -test-timeouts-enabled YES -default-test-execution-time-allowance 900 -maximum-test-execution-time-allowance 900 \
    test-without-building
xcrun xcresulttool get test-results summary --path "$run_dir/results.xcresult" >"$run_dir/summary.json"
if ! jq -e '.totalTestCount > 0 and .passedTests == .totalTestCount and .expectedFailures == 0' "$run_dir/summary.json" >/dev/null; then
    echo "screenshots: the $device run did not pass: $run_dir/summary.json" >&2
    exit 1
fi
xcrun xcresulttool export attachments --path "$run_dir/results.xcresult" --output-path "$run_dir/attachments" >/dev/null
xcrun swift "$root/apple/scripts/export-screenshots.swift" "$device" "$run_dir/attachments" "$root/screenshots/$device" \
    "$([ -n "$only" ] && echo some || echo all)"
