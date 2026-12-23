#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The invada-studio-plugins-lv2 rebuild links libmvec into the plugins that call it, so they load. In a debian:trixie
# container, as root, with the network:
#   - trixie's own package fails the check on amd64: an inv_*.so needs _ZGVbN2v_exp with no libmvec in NEEDED and
#     does not dlopen (the positive control: a check every package passes proves nothing). On another architecture
#     the control is skipped and said so;
#   - ours, trixie's source at the pins.txt commit rebuilt by the deb-deps action from packaging/invada-studio-plugins-lv2
#     with the patch and installed over it, is <trixie's version>+deb13u0omx1, sorts above trixie's and below
#     Debian's first stable update, and packaging/invada-studio-plugins-lv2/check.sh says PASS;
#   - the same source and version built WITHOUT the patch fails the check again on amd64 (the sabotage arm).
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
pkg=invada-studio-plugins-lv2
check=$here/packaging/$pkg/check.sh
failures=0
ok() { echo "ok      $1"; }
bad() { echo "FAILED  $1"; failures=$((failures + 1)); }
work=$(mktemp -d)
arch=$(dpkg --print-architecture)

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
read -ra deps < "$here/packaging/$pkg/check-deps"
apt-get install -y -qq --no-install-recommends ca-certificates git dpkg-dev debhelper build-essential lintian \
    "$pkg" "${deps[@]}" >/dev/null
debian_version=$(dpkg-query -W -f='${Version}' "$pkg")

"$check" >"$work/debian.out" 2>&1
rc=$?
if [ "$arch" != amd64 ]; then
    ok "trixie's $debian_version on $arch: the control is amd64's (check.sh exit $rc)"
elif [ "$rc" = 1 ] && grep -q '_ZGVbN2v_exp' "$work/debian.out"; then
    ok "trixie's $debian_version fails the check (positive control: $(grep -m1 'FAIL, inv_' "$work/debian.out"))"
else
    cat "$work/debian.out"; bad "trixie's $debian_version fails the check for _ZGVbN2v_exp (check.sh exit $rc)"
fi

"$here/.github/actions/deb-deps/build.sh" "$work/ours" "$pkg" >"$work/build.log" 2>&1 \
    || { tail -40 "$work/build.log"; bad "ours builds"; exit 1; }
ours=$(dpkg-query -W -f='${Version}' "$pkg")
if [ "$ours" = "$debian_version+deb13u0omx1" ] && dpkg --compare-versions "$ours" gt "$debian_version" \
    && dpkg --compare-versions "$ours" lt "$debian_version+deb13u1"; then
    ok "ours, $ours, sorts above trixie's $debian_version and below Debian's first stable update $debian_version+deb13u1"
else
    bad "ours, $ours, is not $debian_version+deb13u0omx1 between $debian_version and $debian_version+deb13u1"
fi
"$check" >"$work/ours.out" 2>&1
rc=$?
cat "$work/ours.out"
if [ "$rc" = 0 ]; then ok "ours loads and runs every plugin"; else bad "ours loads and runs every plugin (check.sh exit $rc)"; fi

# the unpatched build has ours's version, which apt does not reinstall over ours: ours goes first
apt-get remove -y -qq "$pkg" >/dev/null
INVADA_WITHOUT_PATCH=1 "$here/.github/actions/deb-deps/build.sh" "$work/unpatched" "$pkg" >"$work/unpatched.log" 2>&1 \
    || { tail -40 "$work/unpatched.log"; bad "the unpatched source builds"; exit 1; }
grep -q 'WITHOUT them' "$work/unpatched.log" || bad "the unpatched build is laid out without the patch"
"$check" >"$work/unpatched.out" 2>&1
rc=$?
if [ "$arch" != amd64 ]; then
    ok "the unpatched build on $arch: the sabotage arm is amd64's (check.sh exit $rc)"
elif [ "$rc" = 1 ] && grep -q '_ZGVbN2v_exp' "$work/unpatched.out"; then
    ok "without the patch the check fails again (sabotage: $(grep -m1 'FAIL, inv_' "$work/unpatched.out"))"
else
    cat "$work/unpatched.out"; bad "without the patch the check fails again (check.sh exit $rc)"
fi

[ "$failures" = 0 ] && echo "all passed" || echo "$failures failed"
exit $((failures > 0))
