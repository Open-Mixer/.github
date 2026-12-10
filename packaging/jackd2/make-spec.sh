#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Lay out Fedora's own jack2 packaging for this Fedora release with the jack2 metadata fix as one more patch.
#
#   make-spec.sh <dir>
#
# The source is Fedora's dist-git of jack-audio-connection-kit at the commit of the jackd2-fc<release> line of
# .github/pins.txt (<release> is VERSION_ID of /etc/os-release, or FEDORA): Fedora's spec, its patches and its `sources`
# file, untouched but for three edits. patches/*.patch beside this script are copied beside the spec and named as
# Patch100, Patch101, ... after Fedora's own (the spec's %autosetup -p1 applies them all); the Release <n>%{?dist}
# becomes <n>.omx1%{?dist}, which rpm sorts above Fedora's build of the same release and below its next one; and a
# %changelog entry for that build goes on top. A Release written any other way (%autorelease) is refused: its number
# is not in the spec to extend. JACKD2_WITHOUT_PATCH=1 lays out the same spec and Release without the patches: the
# sabotage arm of the leak check (README.md, "Proof"). PINS replaces .github/pins.txt (tests).
# The upstream tarball is Fedora's Source0: `spectool -g` fetches it and `sha512sum -c sources` checks it against
# Fedora's lookaside sum (the workflow does both).
# PRE: <dir> absent or empty; git. POST: exit 0 with <dir>/jack-audio-connection-kit.spec laid out, else 1, said.
set -euo pipefail

here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
pins=${PINS:-$here/../../.github/pins.txt}
dir=$(readlink -m "${1:?usage: make-spec.sh <dir>}")
with_patch=1
[ "${JACKD2_WITHOUT_PATCH:-}" = 1 ] && with_patch=0
fedora=${FEDORA:-$(. /etc/os-release && echo "${VERSION_ID:-}")}
[ -n "$fedora" ] || { echo "no Fedora release in /etc/os-release, set FEDORA" >&2; exit 1; }

read -r _ url ref < <(grep "^jackd2-fc$fedora " "$pins") || { echo "jackd2-fc$fedora has no line in pins.txt" >&2; exit 1; }
mkdir -p "$dir"
git -C "$dir" init -q
git -C "$dir" fetch -q --depth 1 "$url" "$ref"
git -C "$dir" checkout -q FETCH_HEAD
[ "$(git -C "$dir" rev-parse HEAD)" = "$ref" ] || { echo "jackd2-fc$fedora is not at $ref" >&2; exit 1; }
rm -rf "$dir/.git"
spec=$dir/jack-audio-connection-kit.spec
[ -f "$spec" ] || { echo "no jack-audio-connection-kit.spec at $ref" >&2; exit 1; }

rel=$(sed -nE 's/^Release:[[:space:]]+([0-9]+)%\{\?dist\}$/\1/p' "$spec")
[ -n "$rel" ] || { echo "the Release of $ref is not <n>%{?dist} ($(grep -m1 '^Release:' "$spec")): nothing to extend" >&2; exit 1; }
version=$(sed -nE 's/^Version:[[:space:]]+([^[:space:]]+)$/\1/p' "$spec")
sed -i -E "s/^(Release:[[:space:]]+)$rel%\\{\\?dist\\}$/\\1$rel.omx1%{?dist}/" "$spec"

if [ "$with_patch" = 1 ]; then
    n=100 lines=
    for patch in "$here"/patches/*.patch; do
        cp "$patch" "$dir/"
        lines+="Patch$n: $(basename "$patch")"$'\n'; n=$((n + 1))
    done
    # after Fedora's last Patch line
    last=$(grep -n '^Patch[0-9]*:' "$spec" | tail -1 | cut -d: -f1)
    [ -n "$last" ] || { echo "no Patch line in the spec of $ref to follow" >&2; exit 1; }
    printf '%s' "$lines" > "$dir/.omx-patches"
    sed -i "${last}r $dir/.omx-patches" "$spec"; rm -f "$dir/.omx-patches"
fi

# the .omx1 entry: what Fedora built, plus the fix, for this release
entry="* $(LC_ALL=C date -u -d @"${SOURCE_DATE_EPOCH:-1795392000}" '+%a %b %d %Y') Pau Aliagas <linuxnow@gmail.com> - $version-$rel.omx1
- OpenMixer build of Fedora's jack2 $version-$rel with the jack2 metadata fix
  (https://github.com/jackaudio/jack2/issues/988): the server releases what
  dead clients leave in the Berkeley DB environment.
"
printf '%s\n' "$entry" > "$dir/.omx-entry"
sed -i "/^%changelog$/r $dir/.omx-entry" "$spec"; rm -f "$dir/.omx-entry"
echo "jack-audio-connection-kit $version-$rel.omx1 for fc$fedora in $dir ($([ "$with_patch" = 1 ] && echo with || echo WITHOUT) the metadata fix)"
