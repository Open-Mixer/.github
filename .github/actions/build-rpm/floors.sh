#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Generated lower-layer floors (owner ruling 2026-11-26, .github#312): a package requires every OpenMixer package of a
# lower layer at least at the version it was built against. The version is read from the build root, never typed: a
# spec names its OpenMixer dependencies bare, and the build copy of the spec gets the floor.
#
#   floors.sh apply <spec>       every bare name of a Requires: line that is an OpenMixer package becomes
#                                "<name> >= <the version the build is made against>": the installed version, or, for a
#                                runtime-only dependency the build root does not install, the newest version the build's
#                                own openmixer* repositories serve (what its install checks resolve against; owner ruling
#                                2026-12-03, .github#399). Every bare name of a
#                                BuildRequires: line that is an INSTALLED OpenMixer package gets its installed version, so
#                                the source RPM records the floor it was built on. The spec is the build copy, edited in
#                                place
#   floors.sh check <rpm>...     fails, naming each, a built package that requires an OpenMixer package (installed or
#                                served) with no version (the gate: a missing floor is a defect, as a hand-typed one is)
#
# An OpenMixer package is one installed from an openmixer* repository (the channel, staging, testing) or from a local
# file (@commandline: the contract-bootstrap siblings), or, not installed, one an openmixer* repository serves. A name with a version already, a macro (%{name}...), a file
# path, a rich dependency or a capability such as pkgconfig(...) or a soname is left as it is: rpm generates those, and a
# soname carries its floor in its versioned symbols. <name>%{?_isa} is <name>, of the build's architecture: it gets the floor
# and keeps the macro, and the check reads it back as <name>(x86-64) or <name>(aarch-64). Exit 0 done, 1 a check found an unversioned OpenMixer requirement,
# 2 usage. Env: FLOORS_RPM, FLOORS_DNF (tests).
set -euo pipefail
RPM=${FLOORS_RPM:-rpm}
DNF=${FLOORS_DNF:-dnf}

# ours <name>: prints the installed version of <name> when it is an OpenMixer package, else nothing
ours() {
    local v repo
    v=$("$RPM" -q --qf '%{VERSION}\n' "$1" 2>/dev/null | head -1) || return 0
    [ -n "$v" ] || return 0
    repo=$("$DNF" -q repoquery --installed --qf '%{from_repo}\n' "$1" 2>/dev/null | head -1) || return 0
    case $repo in openmixer*|@commandline) echo "$v" ;; esac
}

# served <name>: prints the newest version of <name> an enabled openmixer* repository serves, else nothing
served() {
    "$DNF" -q repoquery --available --qf '%{repoid} %{version}\n' "$1" 2>/dev/null |
        awk '$1 ~ /^openmixer/ { print $2 }' | sort -V | tail -1
}

# against <name> <kind>: the version the build is made against: the installed one when it is ours; for a Requires
# the build root does not install at all, the newest the openmixer repositories serve. A name installed from another
# repository (Fedora's) is not ours, whatever our channel also serves.
against() {
    if "$RPM" -q "$1" >/dev/null 2>&1; then ours "$1"; return; fi
    [ "$2" != Requires ] || served "$1"
}

plain() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]]; }

# noisa <name>: the package's own name, without the architecture a spec (<name>%{?_isa}) or a built package (<name>(x86-64),
# <name>(aarch-64)) hangs on it: that dependency is the same package, of the build's architecture
noisa() {
    local n=${1%'%{?_isa}'}
    case $n in *'(x86-64)'|*'(aarch-64)') n=${n%(*} ;; esac
    echo "$n"
}

apply() {
    local spec=$1 line out tag rest words w i next v kind name n=0
    out=$(mktemp)
    while IFS= read -r line || [ -n "$line" ]; do
        if [[ $line =~ ^((Build)?Requires:[[:space:]]*)(.*)$ ]]; then
            tag=${BASH_REMATCH[1]} rest=${BASH_REMATCH[3]} kind=${BASH_REMATCH[2]:+Build}Requires
            # a rich dependency ((a or b)) is rpm's own grammar: left whole
            if [[ $rest != *'('* ]]; then
                read -r -a words <<<"${rest//,/ }"
                rest=
                for ((i = 0; i < ${#words[@]}; i++)); do
                    w=${words[i]} next=${words[i + 1]:-}
                    if [[ $next =~ ^(\>=|\<=|=|\>|\<)$ ]]; then
                        rest+="${rest:+ }$w $next ${words[i + 2]:-}"; i=$((i + 2)); continue
                    fi
                    v='' name=$(noisa "$w")
                    plain "$name" && v=$(against "$name" "$kind")
                    if [ -n "$v" ]; then
                        rest+="${rest:+, }$w >= $v"; n=$((n + 1))
                        if [ -n "$(ours "$name")" ]; then echo "floor: $kind $w >= $v (installed in the build root)"
                        else echo "floor: $kind $w >= $v (not installed: the newest its openmixer repositories serve)"; fi
                    else
                        rest+="${rest:+, }$w"
                    fi
                done
                line=$tag$rest
            fi
        fi
        printf '%s\n' "$line" >> "$out"
    done < "$spec"
    cat "$out" > "$spec"; rm -f "$out"
    echo "floors: $n generated in $(basename "$spec")"
}

check() {
    local f req name bad=0
    for f in "$@"; do
        case $f in *.src.rpm) continue ;; esac
        while IFS= read -r req; do
            [ "${req%% *}" = "$req" ] || continue   # versioned
            name=$(noisa "$req")
            plain "$name" || continue
            [ -n "$(against "$name" Requires)" ] || continue
            echo "$(basename "$f") requires $req with no version: an OpenMixer package of a lower layer needs its generated floor (.github#312)"
            bad=1
        done < <("$RPM" -qp --requires "$f" 2>/dev/null)
    done
    return "$bad"
}

case ${1:-} in
    apply) [ $# -eq 2 ] || { echo "usage: floors.sh apply <spec>" >&2; exit 2; }; apply "$2" ;;
    check) shift; [ $# -ge 1 ] || { echo "usage: floors.sh check <rpm>..." >&2; exit 2; }; check "$@" ;;
    *) echo "usage: floors.sh apply <spec> | check <rpm>..." >&2; exit 2 ;;
esac
