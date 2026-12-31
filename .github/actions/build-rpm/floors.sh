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
#                                A Recommends: line is treated as a Requires: line, and each floor on it brings the line
#                                "Conflicts: <name> < <the same version>": rpm installs a package beside an older one it only
#                                recommends, whatever the floor says, and the conflict is what moves the old one up or refuses.
#                                A typed ">=" on a Requires: or Recommends: line that is older than the generated floor is
#                                raised to it, and said; a newer one stays
#   floors.sh check <rpm>...     fails, naming each, a built package that requires or recommends an OpenMixer package (installed
#                                or served) with no version (the gate: a missing floor is a defect, as a hand-typed one is), or
#                                that recommends one with a floor and no conflict with what is below it
#
# An OpenMixer package is one installed from an openmixer* repository (the channel, staging, testing) or from a local
# file (@commandline: the contract-bootstrap siblings), or, not installed, one an openmixer* repository serves. A name with a version already, a macro (%{name}...), a file
# path, a rich dependency or a capability such as pkgconfig(...) or a soname is left as it is: rpm generates those, and a
# soname carries its floor in its versioned symbols. <name>%{?_isa} is <name>, of the build's architecture: it gets the floor
# and keeps the macro, and the check reads it back as <name>(x86-64) or <name>(aarch-64).
# RELEASE-SET-MARK: a package released in the same set as this one, that no repository serves for this architecture yet (two that
# recommend each other: neither can be first), has its version in the release set's list: "<package> <version>" a line, '#' a
# comment. The file is FLOORS_RELEASE_SET, or else RELEASE-SET beside the packed build dependencies (devel-deps/deps-set.sh puts it
# at /var/local/openmixer.org-deps/RELEASE-SET). It is read last: an installed package or one any repository serves never takes its
# version from it. The machine that packs the set writes it; no version in it is typed.
# A recommended package of the spec itself gets the version this build gives it. One of ours (its name says so) that no
# openmixer* or freereac* repository serves and the release set does not list has no version to write: apply REFUSES it by name, and
# a bare FreeREAC one (libreac*, reac-*, freereac-*) on a Requires: line as well; one with a typed version passes. ../floors-bare.txt names those recommended
# bare on purpose. Any other name that nobody serves is left bare, and said.
# Exit 0 done, 1 apply could not find or compare a version or check found a missing floor or conflict, 2 usage or a
# release set that cannot be read.
# Env: FLOORS_RELEASE_SET (the release set's list; one that is named must be there), FLOORS_RPM, FLOORS_DNF, FLOORS_RPMSPEC (tests).
set -euo pipefail
RPM=${FLOORS_RPM:-rpm}
DNF=${FLOORS_DNF:-dnf}
RPMSPEC=${FLOORS_RPMSPEC:-rpmspec}
BARE=$(dirname "$(readlink -f "${BASH_SOURCE[0]}")")/../floors-bare.txt
SET=${FLOORS_RELEASE_SET:-/var/local/openmixer.org-deps/RELEASE-SET}
OWN=''   # "<name> <version>" of each package the spec makes (apply) or of each package checked (check)

# ours <name>: prints the installed version of <name> when it is an OpenMixer package, else nothing
ours() {
    local v repo
    v=$("$RPM" -q --qf '%{VERSION}\n' "$1" 2>/dev/null | head -1) || return 0
    [ -n "$v" ] || return 0
    repo=$("$DNF" -q repoquery --installed --qf '%{from_repo}\n' "$1" 2>/dev/null | head -1) || return 0
    case $repo in openmixer*|freereac*|@commandline) echo "$v" ;; esac
}

# served <name>: prints the newest version of <name> an enabled openmixer* or freereac* repository serves (FreeREAC's channel is
# added beside ours by add-openmixer, release-package freereac-release; its packages, reac-pw, are floored as ours are), else nothing
served() {
    "$DNF" -q repoquery --available --qf '%{repoid} %{version}\n' "$1" 2>/dev/null |
        awk '$1 ~ /^(openmixer|freereac)/ { print $2 }' | sort -V | tail -1
}

# read_set: PRE: none. POST: every line of the release set's list is "<package> <version>", each package once, or there is no list
# and none was named; else exit 2 with the line.
read_set() {
    if [ ! -f "$SET" ]; then
        [ -z "${FLOORS_RELEASE_SET:-}" ] || { echo "floors: the release set $SET (FLOORS_RELEASE_SET) is not there" >&2; exit 2; }
        return 0
    fi
    awk '/^[ \t]*(#|$)/ { next }
         NF != 2 || $1 !~ /^[A-Za-z0-9][A-Za-z0-9._+-]*$/ || $2 !~ /^[0-9][A-Za-z0-9.~^+]*$/ { print "floors: not \"<package> <version>\" in the release set: " $0; bad = 1; next }
         $1 in seen { print "floors: the release set lists " $1 " twice"; bad = 1 }
         { seen[$1] = 1 }
         END { exit bad }' "$SET" >&2 || exit 2
}

# listed <name>: prints the version the release set gives <name> when no repository at all serves that name, else nothing
listed() {
    local v
    [ -f "$SET" ] || return 0
    v=$(awk -v n="$1" '$1 == n { print $2; exit }' "$SET")
    [ -z "$v" ] || [ -n "$("$DNF" -q repoquery --available --qf '%{repoid} %{version}\n' "$1" 2>/dev/null)" ] || echo "$v"
}

# against <name> <kind>: the version the build is made against: the installed one when it is ours; for a Requires
# the build root does not install at all, the newest the openmixer repositories serve, else the release set's. A name installed from another
# repository (Fedora's) is not ours, whatever our channel also serves.
against() {
    local v
    if "$RPM" -q "$1" >/dev/null 2>&1; then ours "$1"; return; fi
    [ "$2" = Requires ] || return 0
    v=$(served "$1")
    echo "${v:-$(listed "$1")}"
}

plain() { [[ $1 =~ ^[A-Za-z0-9][A-Za-z0-9._+-]*$ ]]; }

# noisa <name>: the package's own name, without the architecture a spec (<name>%{?_isa}) or a built package (<name>(x86-64),
# <name>(aarch-64)) hangs on it: that dependency is the same package, of the build's architecture
noisa() {
    local n=${1%'%{?_isa}'}
    case $n in *'(x86-64)'|*'(aarch-64)') n=${n%(*} ;; esac
    echo "$n"
}

# older <a> <b>: version <a> is older than <b>
older() { [ "$1" != "$2" ] && [ "$(printf '%s\n' "$1" "$2" | sort -V | head -1)" = "$1" ]; }

own() { awk -v n="$1" '$1 == n { print $2; exit }' <<<"$OWN"; }

bare_on_purpose() { grep -q "^$1 " "$BARE"; }

# house <name>: a name only this project gives a package, so nobody serving it is an unread index or a release not made yet
house() { [[ $1 =~ ^(lib|nodejs-|python3-)?(openmixer|omx|plugin-hostd|plugin-qualification|plugin-qualify|plugin-db)([0-9-]|$) ]] || reac "$1"; }

# REAC-MARK reac <name>: a name only FreeREAC gives a package (libreac, reac-pw, freereac-release). Its channel is a second one a build
# has to add, so a build without it met the bare name as a stranger's and wrote no floor at all: refused on a Requires: line too
reac() { [[ $1 =~ ^(libreac([0-9-]|$)|reac-|freereac(-|$)) ]]; }

apply() {
    local spec=$1 line out tag rest words w i op v typed kind name n=0 bad=0 below why
    out=$(mktemp)
    if grep -qE '^(Requires|Recommends):' "$spec"; then
        OWN=$("$RPMSPEC" -q --qf '%{NAME} %{VERSION}\n' "$spec" 2>/dev/null) ||
            { echo "floors: $RPMSPEC cannot read the packages of $spec" >&2; rm -f "$out"; return 1; }
    fi
    while IFS= read -r line || [ -n "$line" ]; do
        below=
        if [[ $line =~ ^((Requires|BuildRequires|Recommends):[[:space:]]*)(.*)$ ]]; then
            tag=${BASH_REMATCH[1]} kind=${BASH_REMATCH[2]} rest=${BASH_REMATCH[3]}
            # a rich dependency ((a or b)) is rpm's own grammar: left whole
            if [[ $rest != *'('* ]]; then
                read -r -a words <<<"${rest//,/ }"
                rest=
                for ((i = 0; i < ${#words[@]}; i++)); do
                    w=${words[i]} op=${words[i + 1]:-} typed=
                    name=$(noisa "$w") v='' why=
                    if [[ $op =~ ^(\>=|\<=|=|\>|\<)$ ]]; then
                        typed=${words[i + 2]:-}; i=$((i + 2))
                        # a floor typed for a package of another repository of ours: never kept below the generated one
                        [ "$op" = '>=' ] && [ "$kind" != BuildRequires ] && plain "$name" && [ -z "$(own "$name")" ] &&
                            v=$(against "$name" Requires)
                        if [ -z "$v" ]; then rest+="${rest:+ }$w $op $typed"; continue; fi
                        if [[ $typed == *%* ]]; then
                            echo "floors: $kind $w >= $typed: a macro cannot be compared with the generated floor $v; name it bare" >&2
                            bad=1; continue
                        fi
                        if older "$typed" "$v"; then
                            echo "floor: $kind $w >= $v (typed as $typed, older than the set this is built against: raised)"; n=$((n + 1))
                        else v=$typed; fi
                    elif plain "$name"; then
                        if [ "$kind" = Recommends ] && bare_on_purpose "$name"; then
                            echo "floor: none for $kind $w: bare on purpose (floors-bare.txt)"
                        elif [ "$kind" = Recommends ] && [ -n "$(own "$name")" ]; then v=$(own "$name") why='made by this spec'
                        else
                            v=$(against "$name" "${kind/Recommends/Requires}")
                            why='not installed: the newest its openmixer and freereac repositories serve'
                            if [ -n "$(ours "$name")" ]; then why='installed in the build root'
                            elif [ -n "$v" ] && [ -z "$(served "$name")" ]; then why='from the release set: not served for this architecture yet'; fi
                            if [ -z "$v" ] && { [ "$kind" = Recommends ] || { [ "$kind" = Requires ] && reac "$name" && [ -z "$(own "$name")" ]; }; } &&
                                ! "$RPM" -q "$name" >/dev/null 2>&1; then
                                if house "$name"; then
                                    echo "floors: $kind $w: no openmixer or freereac repository of this build serves it and the release set does not list it, so its floor cannot be written" >&2; bad=1
                                else echo "floor: none for $kind $w: not a package of ours"; fi
                            fi
                        fi
                        [ -z "$v" ] || { echo "floor: $kind $w >= $v ($why)"; n=$((n + 1)); }
                    fi
                    if [ -n "$v" ]; then
                        rest+="${rest:+, }$w >= $v"
                        [ "$kind" != Recommends ] || below+="Conflicts: $name < $v"$'\n'
                    else
                        rest+="${rest:+, }$w"
                    fi
                done
                line=$tag$rest
            fi
        fi
        printf '%s\n%s' "$line" "$below" >> "$out"
    done < "$spec"
    [ "$bad" = 0 ] || { rm -f "$out"; return 1; }
    cat "$out" > "$spec"; rm -f "$out"
    echo "floors: $n generated in $(basename "$spec")"
}

check() {
    local f kind req name bad=0 conflicts
    OWN=$("$RPM" -qp --qf '%{NAME} %{VERSION}\n' "$@" 2>/dev/null) || true
    for f in "$@"; do
        case $f in *.src.rpm) continue ;; esac
        conflicts=$("$RPM" -qp --conflicts "$f" 2>/dev/null) || true
        while read -r kind req; do
            name=$(noisa "${req%% *}")
            plain "$name" || continue
            if [ "${req%% *}" = "$req" ]; then
                if [ "$kind" = recommends ]; then ! bare_on_purpose "$name" || continue; fi
                [ -n "$(against "$name" Requires)" ] || { [ "$kind" = recommends ] && [ -n "$(own "$name")" ]; } || continue
                echo "$(basename "$f") $kind $req with no version: an OpenMixer package of a lower layer needs its generated floor (.github#312)"
                bad=1
            elif [ "$kind" = recommends ] && [[ $req == *' >= '* ]] && [ -z "$(own "$name")" ] && [ -n "$(against "$name" Requires)" ] &&
                ! grep -qxF "$name < ${req##* }" <<<"$conflicts"; then
                echo "$(basename "$f") recommends $req and does not conflict with an older one: rpm would leave the old package beside it"
                bad=1
            fi
        done < <("$RPM" -qp --requires "$f" 2>/dev/null | sed 's/^/requires /'; "$RPM" -qp --recommends "$f" 2>/dev/null | sed 's/^/recommends /')
    done
    return "$bad"
}

case ${1:-} in
    apply) [ $# -eq 2 ] || { echo "usage: floors.sh apply <spec>" >&2; exit 2; }; read_set; apply "$2" ;;
    check) shift; [ $# -ge 1 ] || { echo "usage: floors.sh check <rpm>..." >&2; exit 2; }; read_set; check "$@" ;;
    *) echo "usage: floors.sh apply <spec> | check <rpm>..." >&2; exit 2 ;;
esac
