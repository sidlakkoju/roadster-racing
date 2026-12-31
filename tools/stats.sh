#!/bin/bash
# Prints the all-time downloads of each release file (GitHub), then the visits and events
# GoatCounter counted in the last 30 days: tools/stats.sh [days]
# GoatCounter needs an API key with "Read statistics", from GOATCOUNTER_TOKEN or
# ~/.config/goatcounter/token.
set -euo pipefail
days=${1:-30}
[[ $days =~ ^[0-9]+$ ]] || { echo "Usage: tools/stats.sh [days]" >&2; exit 2; }
api="${GOATCOUNTER_URL:-https://sidlakkoju.goatcounter.com}/api/v0"

echo "Downloads of release files, all time"
"$(dirname "$0")/desktop/downloads.sh"

token=${GOATCOUNTER_TOKEN:-$(cat ~/.config/goatcounter/token 2>/dev/null || true)}
if [[ -z $token ]]; then
  echo "No GoatCounter key: set GOATCOUNTER_TOKEN or write it to ~/.config/goatcounter/token." >&2
  exit 1
fi
# The key goes through stdin, so it never shows in the process list. GoatCounter answers a
# key's first request of the day with a 404, so try again.
get() {
  curl -fsS --retry 2 --retry-all-errors --get "$api/$1" -H @- "${@:2}" <<<"Authorization: Bearer $token"
}
start=$(jq -nr --argjson days "$days" 'now - $days * 86400 | strftime("%Y-%m-%dT00:00:00Z")')
hits=$(get stats/hits -d "start=$start" -d limit=100)
show() {
  jq -r --argjson event "$1" '.hits[] | select(.event == $event) | "\(.count)\t\(.path)"' <<<"$hits"
}
printf '\nVisitors per page, last %s days\n' "$days"
show false
printf '\nVisitors per event, last %s days\n' "$days"
show true
[[ $(jq .more <<<"$hits") == false ]] || echo "Only the 100 most visited are listed." >&2
