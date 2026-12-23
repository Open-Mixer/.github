#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The jackd2 package, without building it: pins.txt pins Debian's packaging repository for trixie and Fedora's for fc45; the
# carried patch has its DEP-3 header (Description, Author, Bug naming jackaudio/jack2#988, Forwarded) and touches only
# jack2's metadata and engine; the release workflow builds trixie, gives the container room in /dev/shm
# and runs the leak check in every cell and the proof before it publishes; and the README says what goes away with
# the patch. tests/jackd2-metadata.sh builds and measures it (packaging/jackd2/README.md, "Proof").
# Then the Bug line is taken out of a copy of the patch and the header check must fail.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
pkg=$here/packaging/jackd2
wf=$here/.github/workflows/jackd2-deb.yml
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

ok() { echo "ok      $1"; }
bad() { echo "FAILED  $1"; failures=$((failures + 1)); }
check() { local name=$1; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }

pinned() { grep -Eq "^jackd2-$1 https://salsa\.debian\.org/multimedia-team/jackd2\.git [0-9a-f]{40}\$" "$here/.github/pins.txt"; }
check "pins.txt pins Debian's jackd2 for trixie" pinned trixie
pinned_fc() { grep -Eq "^jackd2-fc$1 https://src\.fedoraproject\.org/rpms/jack-audio-connection-kit\.git [0-9a-f]{40}\$" "$here/.github/pins.txt"; }
check "pins.txt pins Fedora's jack-audio-connection-kit for fc45" pinned_fc 45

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

check "make-source.sh, make-spec.sh and check.sh are executable" test -x "$pkg/make-source.sh" -a -x "$pkg/make-spec.sh" -a -x "$pkg/check.sh"
check "make-source.sh writes the version version.sh derives, never +omx1" sh -c 'grep -q "version=\$(jackd2_version " "$1" && ! grep -q "+omx1)" "$1"' _ "$pkg/make-source.sh"
# the version: the ruled +deb<N>u0omx1 form, between Debian's own build and its first stable update (dpkg's own order)
if command -v dpkg >/dev/null; then
    # shellcheck source=packaging/jackd2/version.sh
    . "$pkg/version.sh"
    v=$(jackd2_version 1.9.22~dfsg-4 13 2>"$work/verr")
    check "1.9.22~dfsg-4 on Debian 13 is 1.9.22~dfsg-4+deb13u0omx1" test "$v" = 1.9.22~dfsg-4+deb13u0omx1
    check "  ... above Debian's 1.9.22~dfsg-4" dpkg --compare-versions "$v" gt 1.9.22~dfsg-4
    check "  ... below Debian's first stable update 1.9.22~dfsg-4+deb13u1" dpkg --compare-versions "$v" lt 1.9.22~dfsg-4+deb13u1
    # sabotage: the retired +omx1 mark hides Debian's stable update and is refused, named
    if JACKD2_MARK=+omx1 jackd2_version 1.9.22~dfsg-4 13 >/dev/null 2>"$work/verr"; then
        bad "the retired +omx1 mark is refused (it sorts above Debian's stable update)"
    else
        check "the retired +omx1 mark is refused (it sorts above Debian's stable update)" grep -q "does not sort below Debian's first stable update 1.9.22~dfsg-4+deb13u1" "$work/verr"
    fi
    if jackd2_version 1.9.22 13 >/dev/null 2>&1; then bad "a version without a Debian revision is refused"; else ok "a version without a Debian revision is refused"; fi
else
    bad "the version order: no dpkg here (it is measured, never skipped)"
fi
check "the workflow builds trixie" grep -q "releases: '\[\"trixie\"\]'" "$wf"
check "the workflow gives jackd room in /dev/shm" test "$(grep -c -- '--shm-size=1g' "$wf")" -ge 2
check "the workflow builds fc45 RPMs" grep -q "releases: '\[\"45\"\]'" "$wf"
check "every cell, DEB and RPM, runs the leak check" test "$(grep -c 'packaging/jackd2/check.sh 200' "$wf")" = 2
check "nothing publishes before the proof" test "$(grep -c 'needs: \[plan, build, proof\]' "$wf")" = 2 -a "$(grep -c 'needs: \[plan-rpm, build-rpm, proof\]' "$wf")" = 2
check "the README says the pin goes away with the patch" grep -q 'preferences.d/openmixer-jackd2' "$pkg/README.md"

# make-spec.sh over a local copy of Fedora's packaging: the patch is one more Patch, the Release <n>.omx1, a changelog
# entry on top; JACKD2_WITHOUT_PATCH=1 the same Release with no patch (the sabotage arm of the leak check)
fx=$work/distgit
mkdir -p "$fx" && git -C "$fx" init -q
printf 'Name: jack-audio-connection-kit\nVersion: 1.9.22\nRelease:       12%%{?dist}\nPatch0:        jack2-py312.patch\nPatch1:        jack-realtime-compat.patch\n%%prep\n%%autosetup -p1 -n jack2-%%{version}\n%%changelog\n* Thu Jul 24 2025 Fedora Release Engineering <releng@fedoraproject.org> - 1.9.22-12\n- Rebuilt\n' > "$fx/jack-audio-connection-kit.spec"
git -C "$fx" add -A && git -C "$fx" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -m fixture
printf 'jackd2-fc45 %s %s\n' "$fx" "$(git -C "$fx" rev-parse HEAD)" > "$work/pins.txt"
spec=$work/s1/jack-audio-connection-kit.spec
made() { PINS=$work/pins.txt FEDORA=45 "$pkg/make-spec.sh" "$1" >/dev/null 2>"$work/err"; }
check "make-spec.sh lays Fedora's packaging out" made "$work/s1"
check "  ... the patch is one more Patch after Fedora's" grep -qx "Patch100: $(basename "$patch")" "$spec"
check "  ... and sits beside the spec" test -f "$work/s1/$(basename "$patch")"
check "  ... the Release is Fedora's plus .omx1" grep -qx 'Release:       12.omx1%{?dist}' "$spec"
check "  ... its changelog entry is on top" sh -c 'sed -n "/^%changelog/{n;p;q}" "$1" | grep -q " - 1.9.22-12.omx1\$"' _ "$spec"
JACKD2_WITHOUT_PATCH=1 made "$work/s2" || true
check "JACKD2_WITHOUT_PATCH=1: the same Release, no patch" sh -c 'grep -qx "Release:       12.omx1%{?dist}" "$1" && ! grep -q "^Patch100:" "$1"' _ "$work/s2/jack-audio-connection-kit.spec"
sed -i 's/^Release:.*/Release: %autorelease/' "$fx/jack-audio-connection-kit.spec"; git -C "$fx" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -q -am autorelease
printf 'jackd2-fc45 %s %s\n' "$fx" "$(git -C "$fx" rev-parse HEAD)" > "$work/pins.txt"
if made "$work/s3"; then bad "a Release make-spec.sh cannot read is refused"; else ok "a Release make-spec.sh cannot read is refused"; fi
# the version sorts above Fedora's build of the same release and below its next one (rpm's own comparison)
vc() { rpm --eval "%{lua: print(rpm.vercmp('$1', '$2'))}"; }
if command -v rpm >/dev/null; then
    check "1.9.22-12.omx1.fc45 sorts above Fedora's 1.9.22-12.fc45" test "$(vc 1.9.22-12.omx1.fc45 1.9.22-12.fc45)" = 1
    check "  ... and below Fedora's next 1.9.22-13.fc45" test "$(vc 1.9.22-12.omx1.fc45 1.9.22-13.fc45)" = -1
else echo "skip    the version order: no rpm here"; fi

# sabotage: a copy of the patch with no Bug line must fail the header check
sed '/^Bug: /d' "$patch" >"$work/no-bug.patch"
if dep3 "$work/no-bug.patch"; then bad "a patch without its Bug line fails the header check"; else ok "a patch without its Bug line fails the header check"; fi

[ "$failures" = 0 ] && echo "all passed" || echo "$failures failed"
exit $((failures > 0))
