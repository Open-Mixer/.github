#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The linuxsampler package carries LinuxSampler's svn r3593: KXStudio's 2.1.1 dies loading an SFZ whose regions set
# loccN/hiccN on two controllers (Zynthian's Accurate Salamander Grand, KXStudio/Repository#331). In a Debian trixie
# container, as root, with the network:
#   - KXStudio's own linuxsampler 5:2.1.1-1kxstudio2 (the amd64 or arm64 .deb at the sha256 below) crashes
#     (packaging/linuxsampler/check.sh says CRASH: the positive control, a check that never sees the crash proves
#     nothing);
#   - ours, built by the deb-deps action from packaging/linuxsampler at the pins.txt .dsc and installed over it, loads
#     it (check.sh says LOADS);
#   - its version is KXStudio's plus +omx1 and sorts above it;
#   - the same source built without the patch (LINUXSAMPLER_WITHOUT_PATCH=1) crashes again: the patch, not the
#     rebuild, is what fixes it.
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
failures=0
ok() { echo "ok      $1"; }
bad() { echo "FAILED  $1"; failures=$((failures + 1)); }
work=$(mktemp -d)

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates curl git dpkg-dev debhelper build-essential lintian \
    jackd2 perl procps >/dev/null
arch=$(dpkg --print-architecture)
kxstudio=5:2.1.1-1kxstudio2
case $arch in
    amd64) sum=29362ed146cc746b2fc75f34e42abb62beadf2b55043120011f010ca5150575b ;;
    arm64) sum=f058577504935386ce9a298964588b501af09a55f78e81c09c0256e1bc281150 ;;
    *) echo "no KXStudio build pinned for $arch" >&2; exit 2 ;;
esac

# check <name> <expected verdict, 0 LOADS or 1 CRASH>
check() {
    # the builds' Build-Depends take libjack-dev, JACK1's, which removes jackd2: the check needs it back
    apt-get install -y -qq --no-install-recommends jackd2 >/dev/null
    "$here/packaging/linuxsampler/check.sh" | tee "$work/check.out"
    local rc=${PIPESTATUS[0]}
    if [ "$rc" = "$2" ]; then ok "$1"; else bad "$1 (check.sh exit $rc, wanted $2)"; fi
}

deb=linuxsampler_${kxstudio#*:}_$arch.deb
curl -fsSL --retry 6 --retry-all-errors --retry-delay 5 -o "$work/$deb" \
    "https://launchpad.net/~kxstudio-debian/+archive/ubuntu/plugins/+files/$deb"
echo "$sum  $work/$deb" | sha256sum -c --quiet - || { bad "KXStudio's $deb is the pinned one"; exit 1; }
# built for Ubuntu bionic: its dependencies are met by trixie's under other names, so dpkg is told
dpkg -i --force-depends "$work/$deb" >/dev/null
check "KXStudio's linuxsampler $kxstudio crashes (positive control)" 1

"$here/.github/actions/deb-deps/build.sh" "$work/ours" libgig-static linuxsampler >"$work/build.log" 2>&1 \
    || { tail -40 "$work/build.log"; bad "our linuxsampler builds"; exit 1; }
ours=$(dpkg-query -W -f='${Version}' linuxsampler)
if dpkg --compare-versions "$ours" gt "$kxstudio" && [ "$ours" = "$kxstudio+omx1" ]; then
    ok "ours, $ours, sorts above KXStudio's $kxstudio"
else
    bad "ours, $ours, is not $kxstudio+omx1 above KXStudio's"
fi
check "ours loads an SFZ gated by two controllers" 0

LINUXSAMPLER_WITHOUT_PATCH=1 "$here/.github/actions/deb-deps/build.sh" "$work/sabotage" linuxsampler \
    >"$work/sabotage.log" 2>&1 || { tail -40 "$work/sabotage.log"; bad "the build without the patch builds"; exit 1; }
# the same version as ours: dpkg puts the sabotage build in its place
dpkg -i "$work"/sabotage/linuxsampler_*.deb >/dev/null
check "the same source without r3593 crashes again (sabotage)" 1

[ "$failures" = 0 ] && echo "all passed" || echo "$failures failed"
exit $((failures > 0))
