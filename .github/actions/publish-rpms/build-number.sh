#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# build-number.sh <version> <package>...   (paths of the channel tree on stdin)
#
# THE ONE ASSIGNMENT of a build number (docs/release-operations.md, "Republishing a version"): a
# publish of <version> is one more than the highest build number any level of the channel holds for the packages named
# (globs, as already-served.sh takes them), 1 when none holds one. Every level is read (the root, staging/, devel/...):
# a promotion copies a build number up unchanged, so one number names one set of bytes everywhere. The build number is
# the rpm Release's leading integer (<name>-<version>-<n>%{?dist}.<arch>.rpm, the spec's Release reading %{omx_build})
# and the deb revision (<name>_<version>-<n>_<arch>.deb; a native <name>_<version>_<arch>.deb is build 1). A snapshot
# (.git, +git, ~git in its name) is no build of the version and is not counted. Prints the number.
set -euo pipefail
ver=${1:?usage: build-number.sh <version> <package>...}
shift
[ "$#" -gt 0 ] || { echo "build-number.sh: no package names" >&2; exit 2; }
top=0
while IFS= read -r path; do
    base=${path##*/}
    case $base in *.git*|*+git*|*~git*) continue ;; *.rpm|*.deb) ;; *) continue ;; esac
    for name in "$@"; do
        n=
        # shellcheck disable=SC2254 # name is a glob on purpose
        case $base in
            ${name}-${ver}-*.rpm) n=${base#"${base%%-"$ver"-*}"-"$ver"-}; n=${n%%[!0-9]*} ;;
            ${name}_${ver}-*_*.deb) n=${base##*_"$ver"-}; n=${n%%[!0-9]*} ;;
            ${name}_${ver}_*.deb) n=1 ;;
        esac
        [ -n "$n" ] || continue
        [ "$n" -le "$top" ] || top=$n
        break
    done
done
echo $((top + 1))
