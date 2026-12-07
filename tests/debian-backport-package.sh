#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The Debian backports (packaging/backport), without building them: pins.txt pins Debian's packaging repositories for
# trixie; every backport is versioned <testing version>~bpo<N>+1omx1 by the one shared make-source.sh; jackd2's
# carried patch has its DEP-3 header (Description, Author, Bug naming jackaudio/jack2#988, Forwarded) and touches only
# jack2's metadata and engine; the one release workflow builds trixie, gives the container room in /dev/shm, runs each
# package's check in every cell and its proof before it publishes; and each README says what goes away with it.
# tests/<name>-backport.sh builds and measures each (packaging/<name>/README.md, "Proof").
# Then the Bug line is taken out of a copy of the patch and the header check must fail.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
pkg=$here/packaging/jackd2
wf=$here/.github/workflows/debian-backport-deb.yml
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

ok() { echo "ok      $1"; }
bad() { echo "FAILED  $1"; failures=$((failures + 1)); }
check() { local name=$1; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }

pinned() { grep -Eq "^$1-trixie https://salsa\.debian\.org/$2/$1\.git [0-9a-f]{40}\$" "$here/.github/pins.txt"; }
check "pins.txt pins Debian's jackd2 for trixie" pinned jackd2 multimedia-team
check "pins.txt pins Debian's pipewire for trixie" pinned pipewire utopia-team

patches=("$pkg"/patches/*.patch)
check "one patch is carried" test "${#patches[@]}" = 1 -a -f "${patches[0]}"
patch=${patches[0]}

# dep3 <patch>: the header, up to the first ---, carries the fields Debian's DEP-3 asks of a patch not yet upstream
dep3() {
    local head
    head=$(sed '/^---$/q' "$1")
    grep -q '^Description: ' <<<"$head" && grep -q '^Author: ' <<<"$head" \
        && grep -qx 'Bug: https://github.com/jackaudio/jack2/issues/988' <<<"$head" \
        && grep -Eq '^Forwarded: (not-yet|https://github\.com/jackaudio/jack2/pull/[0-9]+)$' <<<"$head"
}
check "the patch has its DEP-3 header" dep3 "$patch"
check "the patch touches jack2's metadata and engine only" \
    test "$(grep '^+++ ' "$patch" | sort | tr '\n' ' ')" = "+++ b/common/JackEngine.cpp +++ b/common/JackMetadata.cpp +++ b/common/JackMetadata.h "

for p in jackd2 pipewire; do
    d=$here/packaging/$p
    check "$p: make-source.sh, check.sh and the proof are executable" \
        test -x "$d/make-source.sh" -a -x "$d/check.sh" -a -x "$here/tests/$p-backport.sh"
    check "$p: make-source.sh is the shared backport's" grep -q "backport/make-source.sh\" $p " "$d/make-source.sh"
    check "$p: check-deps names what its check needs" test -s "$d/check-deps"
    check "$p: the workflow publishes it by its tag" grep -q "'$p-\*'" "$wf"
    check "$p: the README says when it goes away" grep -q '^## When this goes away' "$d/README.md"
done
check "the version is testing's as a backport, ~bpo<N>+1omx1" grep -q 'version=$upstream_version~bpo$bpo+1omx1' \
    "$here/packaging/backport/make-source.sh"
check "the workflow builds trixie" grep -q "releases: '\[\"trixie\"\]'" "$wf"
check "the workflow gives jackd room in /dev/shm" test "$(grep -c -- '--shm-size=1g' "$wf")" -ge 2
check "every cell runs the package's check" grep -q '"packaging/$PACKAGE/check.sh"' "$wf"
check "nothing publishes before the proof" test "$(grep -c 'needs: \[plan, build, proof\]' "$wf")" = 2
check "the README says the pin goes away with the patch" grep -q 'preferences.d/openmixer-jackd2' "$pkg/README.md"

# sabotage: a copy of the patch with no Bug line must fail the header check
sed '/^Bug: /d' "$patch" >"$work/no-bug.patch"
if dep3 "$work/no-bug.patch"; then bad "a patch without its Bug line fails the header check"; else ok "a patch without its Bug line fails the header check"; fi

[ "$failures" = 0 ] && echo "all passed" || echo "$failures failed"
exit $((failures > 0))
