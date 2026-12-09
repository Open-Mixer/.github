#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# release-preflight/api-get.sh, the one GitHub API read of the release preflight and the devel bump check (.github#480):
# a spent quota (403/429 with x-ratelimit-remaining: 0, or retry-after) waits for the reset and reads again; a 403 with
# no rate-limit header is a refusal and comes back at once; a quota still spent after the last read, or one whose reset
# is further than the limit, exits 3 and says it is the quota, never a repository answer. curl, sleep and the clock are
# fakes: each answer is a line "code [header: value ...]" of $ANSWERS, consumed in order.
# Then every GitHub API read in the two actions goes through it: no bare curl to api.github.com is left there.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
get=$here/.github/actions/release-preflight/api-get.sh
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'SH'
#!/bin/bash
n=$(cat "$COUNT" 2>/dev/null || echo 0); n=$((n + 1)); echo "$n" > "$COUNT"
line=$(sed -n "${n}p" "$ANSWERS")
hdr='' out=''
while [ $# -gt 0 ]; do case $1 in -D) hdr=$2; shift ;; -o) out=$2; shift ;; esac; shift; done
code=${line%% *}; rest=${line#"$code"}
printf 'HTTP/2 %s\r\n' "$code" > "$hdr"
for h in $rest; do printf '%s\r\n' "${h/=/: }" >> "$hdr"; done
echo '{}' > "$out"
printf '%s' "$code"
SH
# shellcheck disable=SC2016 # the fake expands its own arguments
printf '#!/bin/bash\necho "$1" >> "$SLEPT"\n' > "$tmp/bin/sleep"
printf '#!/bin/bash\necho 1000\n' > "$tmp/bin/now"
chmod +x "$tmp/bin/"*
fail=0
# arm <name> <want-stdout> <want-exit> <want-sleeps> <answers...>
arm() {
  local name=$1 want=$2 wantrc=$3 wantslept=$4; shift 4
  printf '%s\n' "$@" > "$tmp/answers"; rm -f "$tmp/count" "$tmp/slept" "$tmp/err"; touch "$tmp/slept"
  local got rc=0
  got=$(CURL="$tmp/bin/curl" SLEEP="$tmp/bin/sleep" NOW="$tmp/bin/now" ANSWERS="$tmp/answers" COUNT="$tmp/count" \
    SLEPT="$tmp/slept" API_RATE_WAIT_MAX="${MAXW:-3600}" "$get" tok application/vnd.github+json https://api.example/x "$tmp/out" 2>"$tmp/err") || rc=$?
  local slept; slept=$(paste -sd, "$tmp/slept")
  if [ "$got" = "$want" ] && [ "$rc" = "$wantrc" ] && [ "$slept" = "$wantslept" ]; then
    echo "ok   $name"
  else
    echo "FAIL $name: printed '$got' exit $rc slept '$slept', wanted '$want' exit $wantrc slept '$wantslept'"; sed 's/^/     /' "$tmp/err"; fail=1
  fi
}
arm 'a 200 is read once'                        200 0 ''      '200'
arm 'a 404 is an answer'                        404 0 ''      '404'
arm 'a 403 with no rate-limit header is a refusal' 403 0 ''   '403'
arm '403 quota spent waits for the reset'       200 0 '65'    '403 x-ratelimit-remaining=0 x-ratelimit-reset=1060' '200'
arm '429 retry-after waits that long'           200 0 '60'    '429 retry-after=60' '200'
arm '403 with quota left is a refusal'          403 0 ''      '403 x-ratelimit-remaining=12 x-ratelimit-reset=1060'
arm 'a reset already past waits one second'     200 0 '1'     '403 x-ratelimit-remaining=0 x-ratelimit-reset=900' '200'
arm 'still spent after three reads exits 3'     403 3 '65,65' '403 x-ratelimit-remaining=0 x-ratelimit-reset=1060' \
                                                              '403 x-ratelimit-remaining=0 x-ratelimit-reset=1060' \
                                                              '403 x-ratelimit-remaining=0 x-ratelimit-reset=1060'
grep -q 'quota of this token is spent' "$tmp/err" || { echo "FAIL the spent-quota error does not name the quota"; fail=1; }
grep -q 'not an answer about the repository' "$tmp/err" || { echo "FAIL the spent-quota error does not say it is no answer"; fail=1; }
MAXW=30 arm 'a reset past the limit exits 3 at once' 403 3 '' '403 x-ratelimit-remaining=0 x-ratelimit-reset=1060'
# every GitHub API read of the two actions goes through api-get.sh
for a in release-preflight devel-bump-check; do
  f=$here/.github/actions/$a/action.yml
  bare=$(grep -n 'curl' "$f" | grep -v '^\s*#' || true)
  if [ -n "$bare" ]; then echo "FAIL $a reads with a bare curl:"; echo "$bare"; fail=1; else echo "ok   $a: no bare curl"; fi
  grep -q 'api-get.sh' "$f" || { echo "FAIL $a never calls api-get.sh"; fail=1; }
done
exit $fail
