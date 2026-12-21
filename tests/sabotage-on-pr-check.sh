#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The sabotage-on-pr-check action: its planted arms pass, a tree is red/green/empty as it should be, the shared workflow
# is wired to it, and a checker blind to one rule is caught: each sabotaged copy of the script (job condition ignored, step
# condition ignored, startsWith unknown, negation dropped, only the step name read) goes red on its own arm.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
act=$here/.github/actions/sabotage-on-pr-check
chk=$act/check.py
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }

[ -f "$chk" ] || fail "no $chk"
python3 -I "$chk" --self-test | grep -q 'self-test green (16 planted arms)' || fail "self-test not green"

tree() { # name yaml -> dir
  mkdir -p "$tmp/$1/.github/workflows"; printf '%b\n' "$2" > "$tmp/$1/.github/workflows/ci.yml"; echo "$tmp/$1"
}
rc_of() { local rc=0; python3 -I "$chk" "$1" >/dev/null 2>&1 || rc=$?; echo "$rc"; }
want() { [ "$3" = "$2" ] || fail "$1: rc $3, want $2"; }

want "gated step" 1 "$(rc_of "$(tree gated 'jobs:\n  t:\n    steps:\n      - name: sabotage\n        if: github.event_name != '"'"'pull_request'"'"'\n        run: x')")"
want "gated job" 1 "$(rc_of "$(tree gatedjob 'jobs:\n  a-sabotage:\n    if: github.event_name == '"'"'push'"'"'\n    steps:\n      - run: x')")"
want "ungated" 0 "$(rc_of "$(tree clean 'jobs:\n  t:\n    steps:\n      - name: sabotage\n        run: x')")"
mkdir -p "$tmp/empty"; want "no workflows dir" 2 "$(rc_of "$tmp/empty")"
mkdir -p "$tmp/nowf/.github/workflows"; want "no workflow file" 2 "$(rc_of "$tmp/nowf")"
out=$(python3 -I "$chk" "$(tree gated2 'jobs:\n  t:\n    steps:\n      - name: sabotage\n        if: github.event_name != '"'"'pull_request'"'"'\n        run: x')" 2>&1 || true)
grep -q 'ci.yml:5: step' <<<"$out" || fail "the hit does not name file:line"

# the shared workflow reads it for every repository, on by default
grep -q 'actions/sabotage-on-pr-check@openmixer-v1' "$here/.github/workflows/public-sources-check.yml" || fail "public-sources-check.yml does not run the action"
awk '/^      sabotage-on-pr:/{f=1} f&&/default:/{print; exit}' "$here/.github/workflows/public-sources-check.yml" | grep -q 'default: true' || fail "the sabotage-on-pr input is not on by default"
# and this repository reads its own workflows with it
grep -q 'sabotage-on-pr-check' "$here/.github/workflows/ci.yml" || fail "ci.yml does not run the action on this repository"

# a guard blind to one rule is caught
sab() { # name sed-expression
  sed -e "$2" "$chk" > "$tmp/$1.py"; [ "$(cat "$chk")" != "$(cat "$tmp/$1.py")" ] || fail "sabotage $1 changed nothing"
  local rc=0; python3 -I "$tmp/$1.py" --self-test >/dev/null 2>&1 || rc=$?; [ "$rc" = 1 ] || fail "sabotage $1: self-test rc $rc, want 1 (the checker is blind to it)"
}
sab no-job-condition 's/jfalse = holds(jcond) is False/jfalse = False/'
sab no-step-condition 's/if holds(scond) is False:/if False:/'
sab startswith-unknown 's/if v.lower() == "startswith"/if v.lower() == "startswith-off"/'
sab no-negation 's/return U if v is U else (not v)/return v/'
sab name-only 's/for k in ("name", "id", "run", "uses")/for k in ("name",)/'
sab unknown-is-false 's/^    if v is U:$/    if False:/'
echo "ok   sabotage-on-pr-check: arms, trees, wiring, and six sabotaged copies each red"
