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
# Then a debian/changelog entry goes on top (<N> is the major of VERSION_ID, or BPO_N). Its version depends on what
# the stable release's archive itself ships of the source, which the apt index answers (apt-cache madison of the first
# of its binary packages the archive has, outside <release>-backports):
#   - the release's own version or newer (testing's source, not in the release): <Debian version>+deb<N>u0omx1, the one
#     form of every Debian rebuild of ours (owner ruling 2026-12-11, never ~bpo<N>+1omx1 nor +omx1). It sorts above
#     <Debian version>, and for the release's own version below Debian's first stable update, <Debian version>+deb<N>u1,
#     so a Debian stable or security update still replaces it.
#   - older than the release's: refused, because a rebuild of an older version would never install.
# No apt index (no `apt-get update` yet) is refused too: the version cannot be chosen without it.
# The distribution is <release>, not <release>-backports: this is not an upload to Debian's backports archive, and
# lintian refuses a <release>-backports entry whose version does not end in Debian's own ~bpo<N>+<M>, which ours never is.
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
source_name=$(cd "$src" && dpkg-parsechangelog -S Source)
# an archive Packages index, not the dpkg status (apt-cache answers from that alone after the lists are gone)
lists=/var/lib/apt/lists/
eval "$(apt-config shell lists Dir::State::lists/d)"
compgen -G "${lists%/}/*_Packages*" >/dev/null \
    || { echo "no apt index: run apt-get update first, the version depends on what $suite ships of $source_name" >&2; exit 1; }
# release_version: the version of $source_name the release's archive ships (apt-cache madison: the archive's
# Packages, never the installed status, so a rebuild already installed does not count), the highest of its first binary
# package the archive has, outside <release>-backports, with a binNMU's +b<N> taken off; empty when the archive has none
release_version() {
    local bin versions v best=
    for bin in $(sed -n 's/^Package:[[:space:]]*//p' "$src/debian/control"); do
        versions=$(apt-cache madison "$bin" 2>/dev/null | awk -F' [|] ' -v s="$suite" \
            '$3 ~ / Packages$/ && $3 !~ ("[ /]" s "-backports/") {gsub(/ /, "", $2); print $2}')
        [ -n "$versions" ] || continue
        while read -r v; do
            v=${v%+b[0-9]*}
            if [ -z "$best" ] || dpkg --compare-versions "$v" gt "$best"; then best=$v; fi
        done <<<"$versions"
        echo "$best"
        return
    done
}
in_release=$(release_version)
# every rebuild of a Debian source is <Debian version>+deb<N>u0omx1 (owner ruling 2026-12-11), testing's newer source as
# much as the release's own: never ~bpo<N>+1omx1, never +omx1
if [ -z "$in_release" ] || dpkg --compare-versions "$upstream_version" ge "$in_release"; then
    version=$upstream_version+deb${bpo}u0omx1
else
    echo "$name $upstream_version is older than $suite's own $in_release: a rebuild of it would never install" >&2
    exit 1
fi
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
echo "$name $version for $suite (it ships ${in_release:-none}) in $src (${#applied[@]} patch(es) of ours$([ "$with_patches" = 1 ] || echo ', WITHOUT them'))"
