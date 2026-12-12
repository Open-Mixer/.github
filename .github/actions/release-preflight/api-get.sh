#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# api-get.sh <token> <accept> <url> <out>: GET one GitHub API path into <out> and print the HTTP status (000 when no
# answer came). The one read the release preflight and the devel bump check make of the channel repository.
#
# A spent quota is not a verdict (.github#480): the release workflows share one token, and when its hourly REST quota runs
# out GitHub answers 403 (or 429) to every read until the reset, which the callers used to report as a missing
# repository. A 403/429 carrying x-ratelimit-remaining: 0 waits for x-ratelimit-reset, one carrying retry-after waits
# that long, both at most API_RATE_WAIT_MAX seconds a wait (default 3600, a whole primary window), then reads again,
# API_RATE_TRIES reads in all (default 3). A 403 without those headers is a real refusal and is printed at once.
# When the quota is still spent after the last read, stderr says so and when it comes back, and the exit is 3: a caller
# under set -e stops on that line, so no later message can call it a missing repository.
# Env: CURL (default curl), SLEEP (default sleep), NOW (default date +%s): the seams tests/api-get-rate-limit.sh uses.
set -euo pipefail
[ $# -eq 4 ] || { echo "usage: api-get.sh <token> <accept> <url> <out>" >&2; exit 2; }
token=$1 accept=$2 url=$3 out=$4
CURL=${CURL:-curl} SLEEP=${SLEEP:-sleep}
max=${API_RATE_WAIT_MAX:-3600} tries=${API_RATE_TRIES:-3}
now() { if [ -n "${NOW:-}" ]; then "$NOW"; else date +%s; fi; }
hdr=$(mktemp); trap 'rm -f "$hdr"' EXIT
header() { tr -d '\r' < "$hdr" | awk -v k="$1" 'index(tolower($0), k ":") == 1 {sub(/^[^:]*:[ \t]*/, ""); v=$0} END{print v}'; }
n=0
while :; do
  n=$((n + 1))
  : > "$hdr"
  code=$("$CURL" -s --retry 5 --retry-all-errors --retry-delay 3 --connect-timeout 20 -D "$hdr" -o "$out" -w '%{http_code}' \
    -H "Authorization: Bearer $token" -H "Accept: $accept" "$url") || code=000
  case $code in 403|429) ;; *) echo "$code"; exit 0 ;; esac
  remaining=$(header x-ratelimit-remaining) reset=$(header x-ratelimit-reset) after=$(header retry-after)
  wait=''
  if [[ $after =~ ^[0-9]+$ ]]; then
    wait=$after
  elif [ "$remaining" = 0 ] && [[ $reset =~ ^[0-9]+$ ]]; then
    wait=$((reset - $(now) + 5)); [ "$wait" -ge 1 ] || wait=1
  fi
  # no rate-limit header: a refusal, not a quota; the caller judges the code
  [ -n "$wait" ] || { echo "$code"; exit 0; }
  if [ "$n" -ge "$tries" ] || [ "$wait" -gt "$max" ]; then
    when=${reset:+ until $(date -u -d "@$reset" +%H:%M:%SZ 2>/dev/null || echo "$reset")}
    echo "::error::the GitHub API quota of this token is spent$when (HTTP $code on $url after $n reads); this is not an answer about the repository" >&2
    echo "$code"; exit 3
  fi
  echo "::notice::the GitHub API quota of this token is spent (HTTP $code); waiting ${wait}s for it before reading $url again" >&2
  "$SLEEP" "$wait"
done
