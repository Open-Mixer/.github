#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Build the OpenMixer development meta-package, its dependencies read from packages.yml (Open-Mixer/.github#466).
#
#   build.sh rpm|deb <output dir> [<packages.yml>]
#
# meta.py writes the subpackages (one per layer) and the Requires/Depends into a copy of this directory, so the list is
# read from its one declaration and never copied here. The RPM's Version-Release and the DEB's version are one release:
# a build where they differ is refused. rpm runs where rpm-build and python3 with PyYAML are; deb where dpkg-dev,
# debhelper, lintian and python3-yaml are.
# Post: <output dir> holds openmixer-devel and one openmixer-devel-<layer> package per layer of the family, and nothing
# was installed.
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
usage='usage: build.sh rpm|deb <output dir> [<packages.yml>]'
kind=${1:?$usage}
out=$(readlink -m "${2:?$usage}")
packages=$(readlink -f "${3:-$here/packages.yml}")
spec=$here/openmixer-devel.spec

version=$(sed -n 's/^Version: *//p' "$spec")
release=$(sed -n 's/^Release: *\([0-9][0-9.]*\)%{?dist}$/\1/p' "$spec")
[ -n "$version" ] && [ -n "$release" ] || { echo "no Version or Release N%{?dist} in $spec" >&2; exit 1; }
debver=$(sed -n '1s/^openmixer-devel (\([^)]*\)).*/\1/p' "$here/debian/changelog")
[ "$debver" = "$version-$release" ] || { echo "debian/changelog says $debver, the spec $version-$release" >&2; exit 1; }

mkdir -p "$out"
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
mkdir "$work/src"
cp "$spec" "$work/src/"
cp -r "$here/debian" "$work/src/debian"
python3 "$here/meta.py" --packages "$packages" render --spec "$work/src/openmixer-devel.spec" --debian "$work/src/debian"
case "$kind" in
rpm)
    rpmbuild --define "_topdir $work" -bb "$work/src/openmixer-devel.spec" >/dev/null
    find "$work/RPMS" -name 'openmixer-devel*.noarch.rpm' -exec cp {} "$out/" \;
    ls "$out"/openmixer-devel*.noarch.rpm
    ;;
deb)
    (cd "$work/src" && dpkg-buildpackage -b -uc -us >/dev/null && lintian --fail-on error,warning ../openmixer-devel_*.changes)
    cp "$work"/openmixer-devel*_all.deb "$out/"
    ls "$out"/openmixer-devel*_all.deb
    ;;
*)
    echo "$usage" >&2
    exit 2
    ;;
esac
