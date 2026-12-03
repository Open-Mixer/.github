#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The LinuxSampler packages, without building them: pins.txt pins KXStudio's three source packages by the sha256 of
# their .dsc; the carried patch is LinuxSampler's r3593 with its DEP-3 header (Description, Author, Origin naming
# r3593, Bug naming KXStudio/Repository#331, Forwarded) and touches only the SFZ lookup table; the version is
# KXStudio's plus +omx1; libgig-static is built and never published; the release workflow checks every cell, runs the
# proof before it publishes, and publishes a tag into a wave's devel channel alone; and the README says what goes away
# with the patch. tests/linuxsampler-sfz.sh builds and measures it (packaging/linuxsampler/README.md, "Proof").
# Then the Bug line is taken out of a copy of the patch and the header check must fail.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
pkg=$here/packaging/linuxsampler
wf=$here/.github/workflows/linuxsampler-deb.yml
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0

ok() { echo "ok      $1"; }
bad() { echo "FAILED  $1"; failures=$((failures + 1)); }
check() { local name=$1; shift; if "$@"; then ok "$name"; else bad "$name"; fi; }

pinned() {
    grep -Eq "^kxstudio-$1 https://launchpad\.net/~kxstudio-debian/\+archive/ubuntu/[a-z]+/\+sourcefiles/$1/5:$2/$1_$2\.dsc [0-9a-f]{64}\$" \
        "$here/.github/pins.txt"
}
check "pins.txt pins KXStudio's libgig-static 4.2.0-1kxstudio2 .dsc" pinned libgig-static 4.2.0-1kxstudio2
check "pins.txt pins KXStudio's linuxsampler 2.1.1-1kxstudio2 .dsc" pinned linuxsampler 2.1.1-1kxstudio2
check "pins.txt pins KXStudio's linuxsampler-plugins 2.1.1-1kxstudio5 .dsc" pinned linuxsampler-plugins 2.1.1-1kxstudio5

patches=("$pkg"/patches/*.patch)
check "one patch is carried" test "${#patches[@]}" = 1 -a -f "${patches[0]}"
patch=${patches[0]}

# dep3 <patch>: the header, up to the first ---, carries the fields DEP-3 asks of an upstream patch carried here
dep3() {
    local head
    head=$(sed '/^--- /q' "$1")
    grep -q '^Description: ' <<<"$head" && grep -q '^Author: ' <<<"$head" \
        && grep -q '^Origin: upstream, LinuxSampler svn r3593' <<<"$head" \
        && grep -qx 'Bug: https://github.com/KXStudio/Repository/issues/331' <<<"$head" \
        && grep -q '^Forwarded: ' <<<"$head"
}
check "the patch has its DEP-3 header" dep3 "$patch"
check "the patch touches the SFZ lookup table only" \
    test "$(grep '^+++ ' "$patch" | tr '\n' ' ')" = "+++ b/src/engines/sfz/LookupTable.cpp "

builds=("$pkg"/trixie-patches/*.patch)
check "the trixie build patches touch only the LSCP grammar" \
    test "$(cat "${builds[@]}" | grep '^+++ ' | sort -u | tr '\n' ' ')" = "+++ b/src/network/lscp.y "
check "the sabotage leaves out patches/ alone" grep -q '\[ "\$with_patch" = 1 \] && quilt+=("\$here"/patches/\*.patch)' "$pkg/make-source.sh"

for s in linuxsampler linuxsampler-plugins libgig-static; do
    check "$s: make-source.sh is executable" test -x "$here/packaging/$s/make-source.sh"
done
check "check.sh is executable" test -x "$pkg/check.sh"
check "the version is KXStudio's plus +omx1" grep -q '(\$version+omx1)' "$pkg/make-source.sh"
check "the workflow builds trixie" grep -q "releases: '\[\"trixie\"\]'" "$wf"
check "the workflow builds amd64 and arm64" grep -q "arches: '\[\"amd64\", \"arm64\"\]'" "$wf"
check "every cell runs the load check" grep -q 'packaging/linuxsampler/check.sh' "$wf"
check "libgig-static is never laid out for publishing" bash -c "! grep -q 'cp dep-debs/libgig' '$wf'"
check "nothing publishes before the proof" test "$(grep -c 'needs: \[plan, build, proof\]' "$wf")" = 2
check "a tag publishes into the wave's devel channel" grep -q 'channel-level: \${{ vars.OMX_DEVEL_CHANNEL }}' "$wf"
check "a tag without a wave is refused" grep -q 'not devel/<wave>' "$wf"
check "the README says the pin goes away with the patch" grep -q 'preferences.d/openmixer-linuxsampler' "$pkg/README.md"

# sabotage: a copy of the patch with no Bug line must fail the header check
sed '/^Bug: /d' "$patch" >"$work/no-bug.patch"
if dep3 "$work/no-bug.patch"; then bad "a patch without its Bug line fails the header check"; else ok "a patch without its Bug line fails the header check"; fi

[ "$failures" = 0 ] && echo "all passed" || echo "$failures failed"
exit $((failures > 0))
