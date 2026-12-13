# shellcheck shell=bash
# The demo server calls of scripts/screenshots.sh, which sources this with `api` set to the API's base URL.

call() { # token method path [json]
    curl --fail-with-body --silent --show-error --max-time 30 -X "$2" -H "Authorization: Bearer $1" \
        -H 'Content-Type: application/json' ${4:+--data "$4"} "${api:?}$3"
}

# Prints the account's `Me`, from the sign-in saved in `token_file` while the server still takes it, or
# else from a new sign-in it saves there. Each account then has one device on the server, whatever the
# number of runs. The password goes to curl on its standard input, never on a command line.
session() { # token-file email-variable password-variable
    local token me result
    if [ -s "$1" ]; then
        token="$(cat "$1")"
        if me="$(call "$token" GET /me 2>/dev/null)"; then
            jq -c --arg token "$token" '{token: $token, me: .}' <<<"$me"
            return
        fi
    fi
    result="$(jq -n --arg email "$2" --arg password "$3" \
        '{email: env[$email], password: env[$password], deviceName: "Store screenshots", platform: "ios"}' |
        curl --fail-with-body --silent --show-error --max-time 30 -H 'Content-Type: application/json' \
            --data @- "${api:?}/auth/sign-in")" || return
    mkdir -p "$(dirname "$1")"
    (umask 077 && jq -r .token <<<"$result" >"$1")
    jq -c '{token, me}' <<<"$result"
}
