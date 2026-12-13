#!/usr/bin/env bash
# An export writes nothing unless every store image is known, at its device's size and, for a whole
# run, all there; scripts/screenshots.sh refuses to start without its device and settings; and a run
# signs in only when it holds no sign-in the server still takes, so runs add no devices.
set -euo pipefail
here="$(cd "$(dirname "$0")" && pwd)"
tmp="$(mktemp -d)"
trap 'rm -rf "$tmp"' EXIT
xcrun swiftc "$here/export-screenshots.swift" -o "$tmp/export"
cat > "$tmp/image.swift" <<'SWIFT'
import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers
let width = Int(CommandLine.arguments[1])!
let height = Int(CommandLine.arguments[2])!
let context = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
    bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
context.setFillColor(CGColor(red: 0.2, green: 0.4, blue: 0.6, alpha: 0.5))
context.fill(CGRect(x: 0, y: 0, width: width, height: height))
let destination = CGImageDestinationCreateWithURL(URL(fileURLWithPath: CommandLine.arguments[3]) as CFURL,
    UTType.png.identifier as CFString, 1, nil)!
CGImageDestinationAddImage(destination, context.makeImage()!, nil)
assert(CGImageDestinationFinalize(destination))
SWIFT
xcrun swiftc "$tmp/image.swift" -o "$tmp/image"
names=(01-home 02-movie-details 03-player 04-now-playing 05-whos-watching 06-stations 07-watch-together)
mkdir "$tmp/attachments"
"$tmp/image" 2880 1800 "$tmp/attachments/mac.png"
"$tmp/image" 100 100 "$tmp/attachments/small.png"
# manifest NAME[:FILE[:failed]]...
manifest() {
    local entries=() entry name file failed
    for entry in "$@"; do
        IFS=: read -r name file failed <<<"$entry"
        entries+=("$(jq -n --arg name "$name" --arg file "${file:-mac.png}" --arg failed "${failed:-}" \
            '{suggestedHumanReadableName: $name, exportedFileName: $file, isAssociatedWithFailure: ($failed != "")}')")
    done
    jq -s '[{attachments: .}]' <<<"${entries[*]:-}" > "$tmp/attachments/manifest.json"
}
all=()
for name in "${names[@]}"; do all+=("store-${name}_0_ABC.png"); done
reject() { # mode what
    rm -rf "$tmp/output"
    mkdir "$tmp/output"
    if "$tmp/export" macos "$tmp/attachments" "$tmp/output" "$1" > "$tmp/log" 2>&1; then
        echo "unexpectedly accepted: $2" >&2; exit 1
    fi
    [ -z "$(find "$tmp/output" -type f)" ] || { echo "wrote images for: $2" >&2; exit 1; }
}
manifest
reject some 'no images'
manifest "${all[@]:1}"
reject all 'a whole run missing one image'
manifest "${all[@]:1}" store-01-home:small.png
reject all 'an image at the wrong size'
manifest "${all[@]:1}" store-01-home:mac.png:failed
reject all 'an image from a failed step'
manifest "${all[@]}" store-08-extra
reject all 'an unknown image'
manifest "${all[@]}" store-01-home
reject all 'a duplicate image'
if "$tmp/export" watch "$tmp/attachments" "$tmp/output" all > "$tmp/log" 2>&1; then
    echo 'unexpectedly accepted an unknown device' >&2; exit 1
fi

rm -rf "$tmp/output"
mkdir "$tmp/output"
printf 'old' > "$tmp/output/10-song-art.png"
manifest "${all[@]}"
"$tmp/export" macos "$tmp/attachments" "$tmp/output" all > "$tmp/log"
written=("$tmp/output"/*)
[ "${written[*]##*/}" = "$(printf '%s.png ' "${names[@]}" | sed 's/ $//')" ]
grep -q 'hasAlpha: no' <<<"$(sips -g hasAlpha "$tmp/output/01-home.png")"
grep -q 'pixelWidth: 2880' <<<"$(sips -g pixelWidth "$tmp/output/01-home.png")"
# A partial run replaces only its own images.
printf 'kept' > "$tmp/output/02-movie-details.png"
manifest store-01-home
"$tmp/export" macos "$tmp/attachments" "$tmp/output" some > "$tmp/log"
[ "$(cat "$tmp/output/02-movie-details.png")" = kept ]

script="$here/../../scripts/screenshots.sh"
if env -i PATH="$PATH" "$script" > "$tmp/log" 2>&1; then echo 'ran without a device' >&2; exit 1; fi
grep -q usage "$tmp/log"
if env -i PATH="$PATH" SCREENSHOTS_SERVER=x "$script" iphone > "$tmp/log" 2>&1; then
    echo 'ran without settings' >&2; exit 1
fi
grep -q 'SCREENSHOTS_EMAIL SCREENSHOTS_PASSWORD SCREENSHOTS_GUEST_EMAIL SCREENSHOTS_GUEST_PASSWORD not set' "$tmp/log"
mkdir "$tmp/bin"
printf '#!/bin/sh\nprintf "%%s" "<plist><dict><key>IOConsoleUsers</key><array><dict><key>CGSSessionScreenIsLocked</key><true/></dict></array></dict></plist>"\n' > "$tmp/bin/ioreg"
chmod +x "$tmp/bin/ioreg"
if env -i PATH="$tmp/bin:$PATH" SCREENSHOTS_SERVER=x SCREENSHOTS_EMAIL=x SCREENSHOTS_PASSWORD=x SCREENSHOTS_GUEST_EMAIL=x \
    SCREENSHOTS_GUEST_PASSWORD=x "$script" macos > "$tmp/log" 2>&1; then echo 'ran on a locked Mac' >&2; exit 1; fi
grep -q 'unlock this Mac' "$tmp/log"
rm "$tmp/bin/ioreg"
cat > "$tmp/bin/curl" <<'FAKE'
#!/usr/bin/env bash
printf '%s\n' "$*" >> "$CURL_LOG"
case "$*" in
    *'Bearer kept'*/me) echo '{"activeProfileId":"p"}' ;;
    */me) exit 22 ;;
    */auth/sign-in) jq -e '.password == "secret"' >/dev/null && echo '{"token":"fresh","me":{"activeProfileId":"p"}}' ;;
    *) exit 99 ;;
esac
FAKE
chmod +x "$tmp/bin/curl"
export CURL_LOG="$tmp/curl.log" PASSWORD=secret EMAIL=maya@example.com
session_of() { # token-file
    # shellcheck disable=SC1091,SC2034 # Checked on its own; it reads api.
    (PATH="$tmp/bin:$PATH" api=https://demo/api/v2 && . "$here/../../scripts/screenshots-api.sh" &&
        session "$1" EMAIL PASSWORD)
}
[ "$(session_of "$tmp/tokens/host.token" | jq -r .token)" = fresh ]
[ "$(cat "$tmp/tokens/host.token")" = fresh ]
[ "$(stat -f %Lp "$tmp/tokens/host.token")" = 600 ]
printf kept > "$tmp/tokens/host.token"
: > "$CURL_LOG"
[ "$(session_of "$tmp/tokens/host.token" | jq -c .)" = '{"token":"kept","me":{"activeProfileId":"p"}}' ]
! grep -q sign-in "$CURL_LOG" || { echo 'signed in again over a working sign-in' >&2; exit 1; }
printf revoked > "$tmp/tokens/host.token"
[ "$(session_of "$tmp/tokens/host.token" | jq -r .token)" = fresh ]
! grep -q secret "$CURL_LOG" || { echo 'the password reached a command line' >&2; exit 1; }
printf revoked > "$tmp/tokens/host.token"
export PASSWORD=wrong
if session_of "$tmp/tokens/host.token" > /dev/null 2>&1; then echo 'accepted a failed sign-in' >&2; exit 1; fi
echo 'screenshot script tests passed'
