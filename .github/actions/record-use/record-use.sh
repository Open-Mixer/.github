#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# record-use.sh <tree> <name> <version> <kind> <who> <exact> <evidence>
#
# THE ONE WRITER of USE (docs/release-operations.md, "Republishing a version"): appends one line
# "<kind> <when> <who> <exact> <evidence>" (tab separated) to <tree>/used/<name>/<version>.tsv, where <tree> is the kind
# tree of the level the use was made from (rpm, staging/rpm, devel/rolling/deb, ...) and <name> the caller's
# package-name, the key built/ uses too. <kind> is build (a consumer's build installed it: who <repo>@<sha>), promote (a
# promotion set named it: who wave:<W> or catch-up) or install (a fleet host installed it: who host:<name>); <exact> is
# the NEVRA (deb: <package>_<version>_<arch>) the use took; <evidence> the run URL, proof record or report. RECORD_WHEN
# overrides the time (UTC, default now). Append-only: a line is never removed, and the same (kind, who, exact) written
# again is the one line already there. Refuses, naming the field, a field that is empty or holds a tab or a newline, and a
# kind it does not know: a use the reader (../release-preflight/used.sh) cannot quote is not recorded.
set -euo pipefail
usage='usage: record-use.sh <tree> <name> <version> <kind> <who> <exact> <evidence>'
[ "$#" -eq 7 ] || { echo "$usage" >&2; exit 2; }
tree=$1 name=$2 version=$3 kind=$4 who=$5 exact=$6 evidence=$7
when=${RECORD_WHEN:-$(date -u +%Y-%m-%dT%H:%MZ)}
case $kind in build | promote | install) ;; *) echo "record-use: refused: kind '$kind' is not build, promote or install" >&2; exit 1 ;; esac
case $name/$version in */*/* | *..* | *[[:space:]]*) echo "record-use: refused: '$name' '$version' is no package name and version" >&2; exit 1 ;; esac
for f in name version who exact evidence when; do
    v=${!f}
    [ -n "$v" ] || { echo "record-use: refused: $f is empty: a use the reader cannot quote is not recorded" >&2; exit 1; }
    case $v in *$'\t'* | *$'\n'*) echo "record-use: refused: $f holds a tab or a newline" >&2; exit 1 ;; esac
done
rec=$tree/used/$name/$version.tsv
mkdir -p "$(dirname "$rec")"
if [ -f "$rec" ] && awk -F'\t' -v k="$kind" -v w="$who" -v e="$exact" '$1 == k && $3 == w && $4 == e { f = 1 } END { exit !f }' "$rec"; then
    echo "record-use: ${rec#"$tree"/} holds $kind $who $exact already"
    exit 0
fi
printf '%s\t%s\t%s\t%s\t%s\n' "$kind" "$when" "$who" "$exact" "$evidence" >> "$rec"
echo "record-use: ${rec#"$tree"/}: $kind $who $exact"
