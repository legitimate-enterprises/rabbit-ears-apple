#!/usr/bin/env bash
# The CarPlay store set, screenshots/carplay/01-playlist.png and 02-now-playing.png, from Apple's CarPlay
# Simulator with an iPhone connected to this Mac. The iPhone runs Rabbit Ears signed in to the demo
# server as SCREENSHOTS_EMAIL's profile; a person moves the head unit to each shot and presses Return.
# Without a connected iPhone or CarPlay Simulator it says so and stops.
#
# shortcut: a person drives the head unit, since nothing scripts CarPlay Simulator; automate it once
# Apple gives it an interface a test can reach.
set -euo pipefail
root="$(cd "$(dirname "$0")/.." && pwd)"
out="$root/screenshots/carplay"

phone="$(xcrun devicectl list devices --quiet --json-output /dev/stdout 2>/dev/null | jq -r '
    first(.result.devices[] | select(.hardwareProperties.reality == "physical"
    and .hardwareProperties.deviceType == "iPhone" and .connectionProperties.tunnelState == "connected")
    | .deviceProperties.name) // empty' || true)"
simulator="$(mdfind 'kMDItemCFBundleIdentifier == "com.apple.CarPlaySimulator"' | head -1)"
if [ -z "$phone" ]; then echo "screenshots-carplay: skipped: no iPhone connected"; exit 0; fi
if [ -z "$simulator" ]; then
    echo "screenshots-carplay: skipped: CarPlay Simulator is not installed (Additional Tools for Xcode)"
    exit 0
fi

open "$simulator"
# The window id of CarPlay Simulator's head unit, the largest window it shows.
window_id() {
    # shellcheck disable=SC2016 # Swift, not shell, inside the quotes.
    xcrun swift -e '
        import CoreGraphics
        let windows = CGWindowListCopyWindowInfo(.optionOnScreenOnly, kCGNullWindowID) as? [[String: Any]] ?? []
        let mine = windows.filter { ($0[kCGWindowOwnerName as String] as? String) == "CarPlay Simulator" }
        func area(_ w: [String: Any]) -> Double {
            let b = w[kCGWindowBounds as String] as? [String: Double] ?? [:]
            return (b["Width"] ?? 0) * (b["Height"] ?? 0)
        }
        if let w = mine.max(by: { area($0) < area($1) }) { print(w[kCGWindowNumber as String] as! Int) }'
}
shoot() { # name instruction
    printf '%s, then press Return: ' "$2"
    read -r _
    local id
    id="$(window_id)"
    [ -n "$id" ] || { echo "screenshots-carplay: CarPlay Simulator shows no window" >&2; exit 1; }
    screencapture -x -o -l "$id" "$out/$1.png"
    local width
    width="$(sips -g pixelWidth "$out/$1.png" | awk '/pixelWidth/ { print $2 }')"
    [ "$width" -ge 800 ] || { echo "screenshots-carplay: $1.png is only $width pixels wide" >&2; exit 1; }
}
mkdir -p "$out"
echo "Connect $phone to CarPlay Simulator, with Rabbit Ears signed in to the demo as Maya."
shoot 01-playlist "On the head unit, open Rabbit Ears > Playlists > Road Trip"
shoot 02-now-playing "Play Monkeys Spinning Monkeys from it and open Now Playing"
echo "Wrote $out; stop playback on $phone."
