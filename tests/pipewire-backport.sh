#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The pipewire backport carries the jack_client_close fix (PipeWire #5455, upstream 3aa4cf18f, released in 1.6.10) that
# trixie's 1.4.2 lacks. In a debian:trixie container, as root, with the network:
#   - trixie's own pipewire-jack is older than 1.6.10 (the positive control: a version gate that every build passes
#     proves nothing);
#   - ours, Debian testing's pipewire rebuilt as a backport by the deb-deps action from packaging/pipewire at the
#     pins.txt commit and installed over it, is 1.6.10 or newer, <testing version>~bpo13+1omx1, and sorts above
#     trixie's and above the Zynthian image's 1.4.2-1+rpt5+zynthian1;
#   - it serves JACK clients through pw-jack (packaging/pipewire/check.sh says PASS);
#   - the check says FAIL when the server is not the version it is asked for (its sabotage: a check that cannot fail
#     proves nothing).
set -uo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)
failures=0
ok() { echo "ok      $1"; }
bad() { echo "FAILED  $1"; failures=$((failures + 1)); }
work=$(mktemp -d)

export DEBIAN_FRONTEND=noninteractive
apt-get update -qq
apt-get install -y -qq --no-install-recommends ca-certificates git dpkg-dev debhelper build-essential lintian \
    pipewire-bin pipewire-jack jack-example-tools >/dev/null
debian_version=$(dpkg-query -W -f='${Version}' pipewire-jack)
if dpkg --compare-versions "${debian_version%%-*}" lt 1.6.10; then
    ok "trixie's pipewire-jack $debian_version is older than the fix's 1.6.10 (positive control)"
else
    bad "trixie's pipewire-jack $debian_version already has the fix: this backport is not needed (packaging/pipewire/README.md)"
fi

"$here/.github/actions/deb-deps/build.sh" "$work/ours" pipewire >"$work/build.log" 2>&1 \
    || { tail -40 "$work/build.log"; bad "our pipewire builds"; exit 1; }
ours=$(dpkg-query -W -f='${Version}' pipewire-jack)
if dpkg --compare-versions "${ours%%-*}" ge 1.6.10 && [[ $ours == *~bpo13+1omx1 ]] \
    && dpkg --compare-versions "$ours" gt "$debian_version" && dpkg --compare-versions "$ours" gt 1.4.2-1+rpt5+zynthian1; then
    ok "ours, $ours, has the fix and sorts above trixie's $debian_version and the Zynthian image's 1.4.2-1+rpt5+zynthian1"
else
    bad "ours, $ours, is not a 1.6.10-or-newer <testing version>~bpo13+1omx1 above $debian_version and 1.4.2-1+rpt5+zynthian1"
fi

"$here/packaging/pipewire/check.sh" >"$work/check.out" 2>&1
rc=$?
cat "$work/check.out"
if [ "$rc" = 0 ]; then ok "ours serves JACK clients through pw-jack"; else bad "ours serves JACK clients through pw-jack (check.sh exit $rc)"; fi
if "$here/packaging/pipewire/check.sh" "$debian_version" >"$work/sabotage.out" 2>&1; then
    bad "the check fails when the server is not the version asked for (it passed for $debian_version)"
else
    ok "the check fails when the server is not the version asked for (sabotage: $(grep -m1 FAIL "$work/sabotage.out"))"
fi

[ "$failures" = 0 ] && echo "all passed" || echo "$failures failed"
exit $((failures > 0))
