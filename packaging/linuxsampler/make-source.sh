#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Lay out one of KXStudio's LinuxSampler source packages with LinuxSampler's own fix r3593 as one more quilt patch.
#
#   make-source.sh <dir> [<source>]     <source>: linuxsampler (the default), linuxsampler-plugins or libgig-static
#
# The source is KXStudio's own source package, the .dsc of the kxstudio-<source> line of .github/pins.txt (a Launchpad
# URL and the sha256 of that .dsc). Every file the .dsc names is fetched beside it and checked against the .dsc's
# Checksums-Sha256, then dpkg-source unpacks it: KXStudio's upstream tarball, debian/ and patches, untouched but for
# what trixie does not carry (README.md, "What is built"):
#   - libgig-static: Build-Depends and Depends name Debian's libsndfile1-dev for KXStudio's libgig-static's
#     libsndfile-static. It is built only for the two below to link statically, and never published.
#   - linuxsampler, linuxsampler-plugins: trixie-patches/*.patch and patches/*.patch (r3593) beside this script are
#     appended to debian/patches/series.
#   - linuxsampler-plugins: only the LV2 plugin is built (debian-lv2-only.patch beside its make-source.sh): the VST
#     plugin needs KXStudio's vstsdk2.4, which nobody else carries, and Zynthian loads neither DSSI nor VST.
#   - linuxsampler, linuxsampler-plugins: trixie-rules.patch beside this script, the two lines trixie's GCC 14 needs
#     in debian/rules (C++14, and configure's UNIX98 probe answered).
#   - all three: <package>.lintian-overrides beside their make-source.sh go into debian/: the lintian errors that are
#     KXStudio's layout (/opt), never ours to change.
# A debian/changelog entry <KXStudio version>+omx1 is added on top, so the package sorts above the one it replaces.
# LINUXSAMPLER_WITHOUT_PATCH=1 lays out the same source and version without r3593: the sabotage arm of
# tests/linuxsampler-sfz.sh, which must crash again (README.md, "Proof").
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
pins=$here/../../.github/pins.txt
src=$(readlink -m "${1:?usage: make-source.sh <dir> [linuxsampler|linuxsampler-plugins|libgig-static]}")
source=${2:-linuxsampler}
own=$here/../$source
case $source in
    linuxsampler|linuxsampler-plugins|libgig-static) ;;
    *) echo "make-source: no KXStudio source $source" >&2; exit 1 ;;
esac
with_patch=1
[ "${LINUXSAMPLER_WITHOUT_PATCH:-}" = 1 ] && with_patch=0
suite=${SUITE:-$(. /etc/os-release && echo "${VERSION_CODENAME:-}")}
[ -n "$suite" ] || { echo "no Debian release name in /etc/os-release, set SUITE" >&2; exit 1; }

read -r _ url sum < <(grep "^kxstudio-$source " "$pins") || { echo "kxstudio-$source has no line in pins.txt" >&2; exit 1; }
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
fetch() {
    # Launchpad answers 503 now and then: retry every error, and refuse a file whose sum is not the pinned one
    curl -fsSL --retry 6 --retry-all-errors --retry-delay 5 -o "$work/$2" "$1"
    echo "$3  $work/$2" | sha256sum -c --quiet - || { echo "make-source: $2 is not the pinned file ($3)" >&2; exit 1; }
}
dsc=$(basename "$url")
fetch "$url" "$dsc" "$sum"
# the files the .dsc names, each with the sum the (now pinned) .dsc gives it
while read -r fsum _ fname; do
    fetch "$(dirname "$url")/$fname" "$fname" "$fsum"
done < <(sed -n '/^Checksums-Sha256:/,/^[^ ]/{/^ /p}' "$work/$dsc")
# falkTX's key is not ours to trust: the pin is the .dsc's sum, checked above
(cd "$work" && dpkg-source --no-check -x "$dsc" tree >/dev/null)
rm -rf "$src"
mv "$work/tree" "$src"

if [ "$source" = libgig-static ]; then
    sed -i 's/libsndfile-static/libsndfile1-dev/g' "$src/debian/control"
fi
# quilt patches: trixie-patches/ always (what trixie's toolchain needs), patches/ (r3593) unless sabotaged
if [ "$source" != libgig-static ]; then
    quilt=("$here"/trixie-patches/*.patch)
    [ "$with_patch" = 1 ] && quilt+=("$here"/patches/*.patch)
    for patch in "${quilt[@]}"; do
        cp "$patch" "$src/debian/patches/"
        basename "$patch" >>"$src/debian/patches/series"
    done
fi
# what trixie needs of KXStudio's debian/ (README.md, "What is built"): -E, so a file a patch empties is removed
adapts=("$own"/debian-*.patch)
[ "$source" != libgig-static ] && adapts+=("$here/trixie-rules.patch")
for adapt in "${adapts[@]}"; do
    [ -e "$adapt" ] || continue
    patch -s -E -d "$src" -p1 <"$adapt"
done

# lintian fails a build on an error: the errors that are KXStudio's layout are overridden, each file saying why
for overrides in "$own"/*.lintian-overrides; do
    [ -e "$overrides" ] && cp "$overrides" "$src/debian/"
done

# the +omx1 entry: what KXStudio built, plus the fix, for this release
version=$(cd "$src" && dpkg-parsechangelog -S Version)
entry=$(mktemp)
{
    echo "$source ($version+omx1) $suite; urgency=medium"
    echo
    if [ "$source" = libgig-static ]; then
        echo "  * OpenMixer build of KXStudio's libgig-static $version for $suite, against"
        echo "    Debian's libsndfile, for the LinuxSampler packages to link statically."
    else
        echo "  * OpenMixer build of KXStudio's $source $version for $suite with"
        echo "    LinuxSampler svn r3593: SFZ regions with loccN/hiccN on more than one"
        echo "    controller no longer crash the load (KXStudio/Repository#331)."
    fi
    echo
    echo " -- Pau Aliagas <linuxnow@gmail.com>  $(LC_ALL=C date -u -R -d @"${SOURCE_DATE_EPOCH:-1796256000}")"
    echo
    cat "$src/debian/changelog"
} >"$entry"
mv "$entry" "$src/debian/changelog"
echo "$source $version+omx1 for $suite in $src ($([ "$with_patch" = 1 ] && echo with || echo WITHOUT) r3593)"
