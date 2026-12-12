#!/usr/bin/env bash
# Builds the iOS and Apple TV apps for the simulator from this checkout, then
# installs the iOS app on every iPhone and iPad simulator and the Apple TV app
# on every Apple TV simulator, replacing any copy there. One that was off is
# booted for its install and shut down again after. Launches nothing.
# SIM_SET names another CoreSimulator device set than the user's.
set -euo pipefail
cd "$(dirname "$0")/.."

simctl() { xcrun simctl ${SIM_SET:+--set "$SIM_SET"} "$@"; }

# build <client dir> <platform> <sdk>: the Debug simulator build, incremental
# beside the client's tests; prints the app's path.
build() {
    xcodebuild -project "$1/RabbitEars.xcodeproj" -scheme RabbitEars -derivedDataPath "$1/build" \
        -configuration Debug -destination "generic/platform=$2 Simulator" ARCHS="$(uname -m)" build -quiet >&2
    echo "$1/build/Build/Products/Debug-$3/Rabbit Ears.app"
}

ios_app="$(build ios iOS iphonesimulator)"
tvos_app="$(build tvos tvOS appletvsimulator)"

# One line per iPhone, iPad and Apple TV simulator: udid, state, app.
devices="$(simctl list devices available -j | jq -r --arg ios "$ios_app" --arg tvos "$tvos_app" '
    .devices | to_entries[]
    | (if (.key | test("SimRuntime\\.iOS-")) then $ios elif (.key | test("SimRuntime\\.tvOS-")) then $tvos else empty end) as $app
    | .value[] | select(.deviceTypeIdentifier | test("iPhone|iPad|Apple-TV"))
    | [.udid, .state, $app] | @tsv')"

booted=()
shutdown_booted() { for udid in ${booted[@]+"${booted[@]}"}; do simctl shutdown "$udid" >/dev/null 2>&1 || true; done; }
trap shutdown_booted EXIT

while IFS=$'\t' read -r -u 3 udid state app; do
    [ -n "$udid" ] || continue
    if [ "$state" != Booted ]; then
        booted+=("$udid")
        perl -e 'alarm shift; exec @ARGV' 600 xcrun simctl ${SIM_SET:+--set "$SIM_SET"} bootstatus "$udid" -b \
            >/dev/null || {
            echo "simulator $udid did not finish booting within 600s" >&2
            exit 1
        }
    fi
    bundle="$(plutil -extract CFBundleIdentifier raw "$app/Info.plist")"
    simctl uninstall "$udid" "$bundle"
    simctl install "$udid" "$app"
    echo "installed $app on $udid, $state before"
done 3<<<"$devices"
