#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Lay out Debian testing's own source of a package, rebuilt for a stable release the way Debian builds a backport,
# with our patches as more quilt patches.
#
#   make-source.sh <name> <dir>
#
# The rule (owner ruling 2026-12-07) for every package we ship newer than the stable release: the stable release's
# backports binary as it is when there is one; otherwise Debian testing's source package, rebuilt as a backport, with
# only our patches added. This script does the second.
#
# The source is the Debian packaging repository at the commit of the <name>-<release> line of .github/pins.txt
# (<release> is VERSION_CODENAME of /etc/os-release, or SUITE): Debian's upstream tree, debian/ and patches, untouched.
# packaging/<name>/patches/*.patch are appended to debian/patches/series. packaging/<name>/adjust.sh <dir>, when it
# exists, makes the one change to Debian's packaging that the stable release needs, and says why in its own header.
# Then a debian/changelog entry <Debian version>~bpo<N>+1omx1 goes on top, versioned as Debian's own backports are (<N>
# is the major of VERSION_ID, or BPO_N). It sorts above the stable release's build and below Debian's next upload. Its
# distribution is <release>, not <release>-backports: this is not an upload to Debian's backports archive, and lintian
# refuses a <release>-backports entry whose version does not end in Debian's own ~bpo<N>+<M>.
# OMX_BACKPORT_WITHOUT_PATCHES=1 lays out the same source and version without packaging/<name>/patches: the sabotage
# arm of a package's proof, which must fail again without them.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
name=${1:?usage: make-source.sh <name> <dir>}
src=$(readlink -m "${2:?usage: make-source.sh <name> <dir>}")
pins=$here/../../.github/pins.txt
pkg=$here/../$name
[ -d "$pkg" ] || { echo "no packaging/$name" >&2; exit 1; }
with_patches=1
[ "${OMX_BACKPORT_WITHOUT_PATCHES:-}" = 1 ] && with_patches=0
suite=${SUITE:-$(. /etc/os-release && echo "${VERSION_CODENAME:-}")}
[ -n "$suite" ] || { echo "no Debian release name in /etc/os-release, set SUITE" >&2; exit 1; }
bpo=${BPO_N:-$(. /etc/os-release && echo "${VERSION_ID%%.*}")}
[[ $bpo =~ ^[0-9]+$ ]] || { echo "no Debian release number in /etc/os-release, set BPO_N" >&2; exit 1; }

read -r _ url ref < <(grep "^$name-$suite " "$pins") || { echo "$name-$suite has no line in pins.txt" >&2; exit 1; }
mkdir -p "$src"
git -C "$src" init -q
git -C "$src" fetch -q --depth 1 "$url" "$ref"
git -C "$src" checkout -q FETCH_HEAD
[ "$(git -C "$src" rev-parse HEAD)" = "$ref" ] || { echo "$name-$suite is not at $ref" >&2; exit 1; }
rm -rf "$src/.git"

applied=()
if [ "$with_patches" = 1 ]; then
    for patch in "$pkg"/patches/*.patch; do
        [ -e "$patch" ] || continue
        cp "$patch" "$src/debian/patches/"
        basename "$patch" >>"$src/debian/patches/series"
        applied+=("$(basename "$patch")")
    done
fi
adjusted=
if [ -x "$pkg/adjust.sh" ]; then
    adjusted=$("$pkg/adjust.sh" "$src")
fi

# the backport entry: Debian testing's version, rebuilt for this release, plus what we add
upstream_version=$(cd "$src" && dpkg-parsechangelog -S Version)
version=$upstream_version~bpo$bpo+1omx1
entry=$(mktemp)
{
    echo "$name ($version) $suite; urgency=medium"
    echo
    echo "  * OpenMixer rebuild of Debian's $name $upstream_version for $suite."
    for p in "${applied[@]}"; do echo "  * debian/patches/$p"; done
    [ -z "$adjusted" ] || echo "  * $adjusted"
    echo
    echo " -- Pau Aliagas <linuxnow@gmail.com>  $(LC_ALL=C date -u -R -d @"${SOURCE_DATE_EPOCH:-1796601600}")"
    echo
    cat "$src/debian/changelog"
} >"$entry"
mv "$entry" "$src/debian/changelog"
echo "$name $version for $suite in $src (${#applied[@]} patch(es) of ours$([ "$with_patches" = 1 ] || echo ', WITHOUT them'))"
