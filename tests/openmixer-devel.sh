#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
#
# The development meta-package (Open-Mixer/.github#466), on one distribution:  tests/openmixer-devel.sh rpm|deb
#
# packages/openmixer-devel/build.sh builds openmixer-devel and one openmixer-devel-<layer> per layer, and each one's
# dependencies are EXACTLY what `meta.py list <layer>` reads from packages.yml (nothing added, nothing lost); the
# committed spec and control hold nothing between their markers, so no list is ever hand-copied into them. Red arms:
# a name declared twice, an unknown key, an entry naming no package, a missing marker, a channel name its index does
# not serve, and two sabotages (a list edited after the render, a dependency dropped from a built package) that the
# exactness check must see. Nothing is installed.
# Run in a container: fedora:45 with rpm-build and python3-pyyaml; debian:trixie with dpkg-dev, debhelper, lintian and
# python3-yaml.
set -uo pipefail
kind=${1:?usage: tests/openmixer-devel.sh rpm|deb}
root=$(cd "$(dirname "$0")/.." && pwd)
pkg=$root/packaging/openmixer-devel
meta=$pkg/meta.py
work=$(mktemp -d)
trap 'rm -rf "$work"' EXIT
failures=0
step() {
    if [ "$1" -eq 0 ]; then echo "ok   $2"; else echo "FAIL $2"; failures=$((failures + 1)); fi
}
refused() {  # refused <what> <expected message> <command...>: exit 1 and the reason said
    local what=$1 want=$2 out rc
    shift 2
    out=$("$@" 2>&1); rc=$?
    [ "$rc" -eq 1 ] && grep -q -- "$want" <<<"$out"
    step $? "$what: refused ($(tail -1 <<<"$out"))"
}
deps_of() {  # deps_of <package file>: its package dependencies, one per line, sorted
    if [ "$kind" = rpm ]; then
        rpm -qp --requires "$1" 2>/dev/null | grep -v '^rpmlib(' | sed 's/ .*//' | sort
    else
        dpkg-deb -f "$1" Depends | tr ',' '\n' | sed 's/^ *//; s/ .*//' | grep . | sort
    fi
}
file_of() {  # file_of <dir> <package name>
    if [ "$kind" = rpm ]; then ls "$1/$2"-[0-9]*.noarch.rpm 2>/dev/null; else ls "$1/$2"_[0-9]*_all.deb 2>/dev/null; fi
}
exact() {  # exact <dir> <packages.yml>: every layer's built dependencies equal its declared list; prints what differs
    local dir=$1 decl=$2 layer bad=0 f
    for layer in $(python3 -c 'import sys,yaml; print(" ".join(yaml.safe_load(open(sys.argv[1]))["layers"]))' "$decl"); do
        want=$(python3 "$meta" --packages "$decl" list "$layer" "$kind" | sort)
        [ -n "$want" ] || continue
        f=$(file_of "$dir" "openmixer-devel-$layer")
        [ -n "$f" ] || { echo "  no package openmixer-devel-$layer"; bad=1; continue; }
        diff <(echo "$want") <(deps_of "$f") >/dev/null || { echo "  openmixer-devel-$layer differs from packages.yml:"; diff <(echo "$want") <(deps_of "$f") | sed 's/^/    /'; bad=1; }
    done
    return $bad
}

# ---- the declaration and the committed files
python3 "$meta" list all "$kind" >/dev/null
step $? "packages.yml reads (all $kind names: $(python3 "$meta" list all "$kind" | wc -l))"
for f in "$pkg/openmixer-devel.spec" "$pkg/debian/control"; do
    awk '/^# BEGIN openmixer-devel/{on=1; next} /^# END openmixer-devel/{on=0} on' "$f" | grep -q .
    [ $? -ne 0 ]; step $? "$(basename "$f") holds nothing between its markers (the list is never copied into it)"
done

# ---- the build: one package per layer, each depending on exactly its declared list
build=$work/out
bash "$pkg/build.sh" "$kind" "$build" >"$work/build.log" 2>&1
step $? "build.sh $kind builds ($(tail -1 "$work/build.log"))"
[ -n "$(file_of "$build" openmixer-devel)" ]; step $? "the top meta openmixer-devel is built"
deps_of "$(file_of "$build" openmixer-devel)" > "$work/top"
for layer in $(python3 -c 'import sys,yaml; print(" ".join(yaml.safe_load(open(sys.argv[1]))["layers"]))' "$pkg/packages.yml"); do
    [ -n "$(python3 "$meta" list "$layer" "$kind")" ] || continue
    grep -qx "openmixer-devel-$layer" "$work/top"; step $? "openmixer-devel requires its layer openmixer-devel-$layer"
done
exact "$build" "$pkg/packages.yml"; baseline=$?; step $baseline "every layer's dependencies are exactly packages.yml's $kind list"
# a sabotage proves something only over a green baseline: a build that failed differs from every list
[ "$baseline" -eq 0 ] || { echo "FAIL the sabotages below need the green baseline above"; failures=$((failures + 1)); }

# sabotage 1: the list moves after the build -- the exactness check must see the package no longer matches it
sed '0,/^      - make$/s//      - make\n      - omx-sabotage-added/' "$pkg/packages.yml" > "$work/moved.yml"
exact "$build" "$work/moved.yml" >/dev/null; [ $? -ne 0 ] && [ "$baseline" -eq 0 ]
step $? "sabotage: a name added to packages.yml after the build reads as a difference"
# sabotage 2: a dependency dropped from the built package (built from a list missing one name)
sed '/^      - make$/d' "$pkg/packages.yml" > "$work/short.yml"
bash "$pkg/build.sh" "$kind" "$work/short" "$work/short.yml" >/dev/null 2>&1
[ -n "$(file_of "$work/short" openmixer-devel-toolchain)" ] && ! exact "$work/short" "$pkg/packages.yml" >/dev/null
step $? "sabotage: a package built without one declared name reads as a difference"

# ---- served: a channel layer against the channel's index
python3 "$meta" list channel "$kind" > "$work/index"
python3 "$meta" served channel "$kind" --index "$work/index" >/dev/null 2>&1
step $? "served: the channel layer against an index that lists every name"
sed 1d "$work/index" > "$work/short-index"
refused "served: an index lacking one channel name" "not in" python3 "$meta" served channel "$kind" --index "$work/short-index"
refused "served: the distribution layer has no channel index" "comes from the distribution" python3 "$meta" served toolchain "$kind" --index "$work/index"

# ---- the declaration's refusals
printf 'layers:\n  a:\n    summary: x\n    source: openmixer\n    packages: [p, q]\n  b:\n    summary: y\n    source: openmixer\n    packages: [p]\n' > "$work/dup.yml"
refused "a name declared twice" "declared twice" python3 "$meta" --packages "$work/dup.yml" list all rpm
printf 'layers:\n  a:\n    summary: x\n    source: openmixer\n    floor: 1\n    packages: [p]\n' > "$work/key.yml"
refused "an unknown key" "unknown keys" python3 "$meta" --packages "$work/key.yml" list all rpm
printf 'layers:\n  a:\n    summary: x\n    source: openmixer\n    packages: [{rpm: null, deb: null}]\n' > "$work/none.yml"
refused "an entry naming no package" "names no package" python3 "$meta" --packages "$work/none.yml" list all rpm
printf 'layers:\n  a:\n    summary: x\n    source: somewhere\n    packages: [p]\n' > "$work/src.yml"
refused "an unknown source" "is not one of" python3 "$meta" --packages "$work/src.yml" list all rpm
mkdir -p "$work/nomark/debian"; printf 'Name: x\n' > "$work/nomark/x.spec"; cp "$pkg/debian/control" "$work/nomark/debian/"
refused "a spec without its markers" "must each appear once" python3 "$meta" render --spec "$work/nomark/x.spec" --debian "$work/nomark/debian"

echo "$failures failure(s)"
[ "$failures" -eq 0 ]
