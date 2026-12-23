#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The Debian backports (packaging/backport), without building them: pins.txt pins each one's Debian packaging repository
# for trixie; every backport is versioned <Debian version>+deb<N>u0omx1 by the one shared make-source.sh (owner ruling
# 2026-12-11: never ~bpo<N>+1omx1, never +omx1); the one release workflow builds trixie, gives the container room in
# /dev/shm, runs each package's check in every cell and its proof before it publishes; and each README says what goes
# away with it. tests/<name>-backport.sh builds and measures each (packaging/<name>/README.md, "Proof"). jackd2 is not
# one of them: it keeps its own workflow and test (jackd2-deb.yml, tests/jackd2-package.sh).
# Then the ~bpo form is put back into a copy of make-source.sh and the version check must fail.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
wf=$here/.github/workflows/debian-backport-deb.yml
ms=$here/packaging/backport/make-source.sh
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
BACKPORTS=(pipewire:utopia-team invada-studio-plugins-lv2:debian)

ok() { echo "ok      $1"; }
bad() { echo "FAILED  $1"; failures=$((failures + 1)); }
check() { local name=$1; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }

pinned() { grep -Eq "^$1-trixie https://salsa\.debian\.org/$2/$1\.git [0-9a-f]{40}\$" "$here/.github/pins.txt"; }
# ruled <make-source.sh>: every version it writes is the +deb<N>u0omx1 form, and the ~bpo / +omx1 forms are gone
ruled() { grep -q 'version=$upstream_version+deb${bpo}u0omx1' "$1" && ! grep -Eq '^[^#]*version=[^#]*(~bpo|[^u0-9]omx1)' "$1"; }

for e in "${BACKPORTS[@]}"; do
    p=${e%%:*} team=${e#*:} d=$here/packaging/${e%%:*}
    check "pins.txt pins Debian's $p for trixie" pinned "$p" "$team"
    check "$p: make-source.sh, check.sh and the proof are executable" \
        test -x "$d/make-source.sh" -a -x "$d/check.sh" -a -x "$here/tests/$p-backport.sh"
    check "$p: make-source.sh is the shared backport's" grep -q "backport/make-source.sh\" $p " "$d/make-source.sh"
    check "$p: check-deps names what its check needs" test -s "$d/check-deps"
    check "$p: the workflow publishes it by its tag" grep -q "'$p-\*'" "$wf"
    check "$p: the README says when it goes away" grep -q '^## When this goes away' "$d/README.md"
done
check "every rebuild is <Debian version>+deb<N>u0omx1, never ~bpo nor +omx1" ruled "$ms"
check "an older version than the release's is refused" grep -q 'would never install' "$ms"
check "the workflow builds trixie" grep -q "releases: '\[\"trixie\"\]'" "$wf"
check "the workflow gives the JACK server room in /dev/shm" test "$(grep -c -- '--shm-size=1g' "$wf")" -ge 2
check "every cell runs the package's check" grep -q '"packaging/$PACKAGE/check.sh"' "$wf"
check "nothing publishes before the proof" test "$(grep -c 'needs: \[plan, build, proof\]' "$wf")" = 2
check "jackd2 is not built here (its own workflow builds it)" bash -c "! grep -q \"'jackd2-\\*'\" '$wf'"

# sabotage: the ~bpo form put back must fail the version check
sed 's/version=$upstream_version+deb${bpo}u0omx1/version=$upstream_version~bpo$bpo+1omx1/' "$ms" >"$work/make-source.sh"
if ruled "$work/make-source.sh"; then bad "the ~bpo form put back fails the version check"; else ok "the ~bpo form put back fails the version check"; fi

[ "$failures" = 0 ] && echo "all passed" || echo "$failures failed"
exit $((failures > 0))
