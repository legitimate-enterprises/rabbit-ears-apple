#!/usr/bin/env bash
# Fails when the generator's filter names an operationId that openapi.yaml
# lacks. The compiler catches a missing one; it cannot catch a stale one.
set -euo pipefail

cd "$(dirname "$0")/.."
config=api/openapi-generator-config.yaml
spec=../openapi.yaml

status=0
while read -r op; do
  if ! grep -Eq "^ +operationId: ${op}\$" "$spec"; then
    echo "$config filters operationId $op, which $spec lacks" >&2
    status=1
  fi
done < <(sed -n '/^  operations:/,/^  [a-z]/s/^    - //p' "$config")
exit "$status"
