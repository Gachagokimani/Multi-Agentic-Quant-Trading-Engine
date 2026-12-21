#!/usr/bin/env bash

set +x
set -Eeuo pipefail

NS="quant-lab"
DEPLOYMENT="quant-engine"

read_verified_token() {
    kubectl -n "$NS" exec "deployment/$DEPLOYMENT" -- \
    python -c '
from pathlib import Path
import urllib.request
import json

path = Path("/tmp/quant-operator/token")

if not path.exists():
    raise SystemExit("Runtime token is unavailable")

token = path.read_text().strip()

if len(token) < 32:
    raise SystemExit("Invalid runtime token")

request = urllib.request.Request(
    "http://127.0.0.1:8080/api/state",
    headers={"Authorization": "Bearer " + token}
)

with urllib.request.urlopen(request, timeout=10) as response:
    if response.status != 200:
        raise SystemExit("Authentication failed")
    json.load(response)

print(token)
'
}

display_token() {
    printf '\n'
    printf '%s\n' '======================================================'
    printf '%s\n' '          MULTI-AGENTIC QUANT TRADING ENGINE'
    printf '%s\n' '======================================================'
    printf '%s\n' ' Authentication : VERIFIED'
    printf '%s\n' ' Environment    : PAPER TRADING'
    printf '%s\n' ' Traffic port   : 30882'
    printf '%s\n' ' Namespace      : quant-lab'
    printf ' Retrieved      : %s\n' \
      "$(TZ=Africa/Nairobi date '+%Y-%m-%d %H:%M:%S EAT')"
    printf '%s\n' '------------------------------------------------------'
    printf '%s\n' ' OPERATOR TOKEN'
    printf '\n'
    printf '%s\n' "$1"
    printf '\n'
    printf '%s\n' '------------------------------------------------------'
    printf '%s\n' ' Paste this token into the dashboard login field.'
    printf '%s\n' ' Keep this credential private.'
    printf '%s\n' '======================================================'
    printf '\n'
}

if [[ "${1:-}" == "--watch" ]]; then

    echo "Monitoring engine restarts."
    echo "Press Ctrl+C to stop monitoring."

    LAST=""

    while true; do

        if CURRENT="$(read_verified_token 2>/dev/null)"; then

            if [[ "$CURRENT" != "$LAST" ]]; then
                display_token "$CURRENT"
                LAST="$CURRENT"
            fi

        fi

        sleep 10

    done

else

    kubectl -n "$NS" rollout status \
      "deployment/$DEPLOYMENT" \
      --timeout=300s

    TOKEN="$(read_verified_token)"

    display_token "$TOKEN"

    unset TOKEN

fi
