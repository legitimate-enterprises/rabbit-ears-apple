#!/usr/bin/env bash
# Fails, naming each one, when any variable named is unset or empty.
#
#   apple/scripts/require-env.sh NAME...
set -euo pipefail

[ $# -gt 0 ] || { echo "usage: require-env.sh NAME..." >&2; exit 64; }

missing=0
for name in "$@"; do
    if [ -z "${!name:-}" ]; then
        echo "::error::$name is not set" >&2
        missing=1
    fi
done
exit "$missing"
