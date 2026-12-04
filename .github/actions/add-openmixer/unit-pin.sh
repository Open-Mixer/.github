#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# unit-pin.sh <unit>: a release unit's build reads ITS OWN members' versions, never a newer staged one.
#
# <unit> is OMX_RELEASE_UNIT: <source>=<version>,... (the wave-end promotion sets it on every member while their tags
# run). The staging channel added beside the root holds every version testing ever served, and dnf and apt take the
# newest: plugin-hostd v0.23.9's tag (unit plugin-hostd=0.23.9,plugin-db-qualification=0.1.10, 2026-12-04, run
# 47290474040) installed libplugin-qualification-db 0.1.11, a later wave's, and its %check found docs/guide.md
# generated from other words than the ones committed. The proof had installed 0.1.10; the tag built against 0.1.11.
#
# Pre: the channels are added (rpm: dnf repositories; deb: apt sources, `apt-get update` done).
# Post, per member <source>=<version>:
#   rpm  every binary package built from <source> at another version is excluded (excludepkgs in UP_DNF_CONF,
#        /etc/dnf/dnf.conf), so each of its packages resolves to <version>;
#   deb  every binary package whose Source (else Package) is <source> is pinned to <version> at priority 1001
#        (UP_APT_PREFS, /etc/apt/preferences.d/90-release-unit), above every other version, older or newer.
# A member the channels hold at other versions but not at <version> is refused by name (exit 1): the unit cannot build
# what it proved. A token whose name no package's source carries is passed with a note: the unit names each member by its
# repository and, where the rpm source is named otherwise (plugin-db-qualification builds plugin-qualification-records),
# by that source beside it (wave_promote.py), and each kind matches the name it records.
# A malformed token is refused too. Empty <unit>: nothing to do (exit 0).
# Inputs for the tests: UP_KIND (rpm or deb; default: rpm where dnf is), UP_RPM_LIST (a file of `<name> <version> <sourcerpm>` lines in place of dnf repoquery),
# UP_APT_LISTS (the directory of *_Packages index files, /var/lib/apt/lists).
set -euo pipefail
unit=${1:-}
[ -n "$unit" ] || exit 0
die() { echo "::error::release unit $unit: $*" >&2; exit 1; }
declare -A WANT=()
for tok in ${unit//,/ }; do
  [[ $tok =~ ^[A-Za-z0-9.+_-]+=[A-Za-z0-9.+~_-]+$ ]] || die "'$tok' is not <source>=<version>"
  WANT[${tok%%=*}]=${tok#*=}
done
kind=${UP_KIND:-}; [ -n "$kind" ] || { command -v dnf >/dev/null && kind=rpm || kind=deb; }
if [ "$kind" = rpm ]; then
  if [ -n "${UP_RPM_LIST:-}" ]; then list=$(cat "$UP_RPM_LIST")
  else list=$(dnf -q repoquery --qf '%{name} %{version} %{sourcerpm}\n' 2>/dev/null); fi
  excl=() 
  for src in "${!WANT[@]}"; do
    v=${WANT[$src]} held=0 seen=0
    while read -r n ver srpm; do
      [ -n "$n" ] || continue
      s=${srpm%.src.rpm}; s=${s%-*}; s=${s%-*}
      [ "$s" = "$src" ] || continue
      seen=1
      if [ "$ver" = "$v" ]; then held=1; else excl+=("$n-$ver-*"); fi
    done <<<"$list"
    [ "$seen" = 1 ] || { echo "release unit: $src names no rpm source here (a repository name; its source is named beside it)"; continue; }
    [ "$held" = 1 ] || die "no channel holds $src at $v"
  done
  conf=${UP_DNF_CONF:-/etc/dnf/dnf.conf}
  if [ "${#excl[@]}" -gt 0 ]; then
    mapfile -t excl < <(printf '%s\n' "${excl[@]}" | sort -u)
    grep -q '^\[main\]' "$conf" 2>/dev/null || echo '[main]' >> "$conf"
    echo "excludepkgs=${excl[*]}" >> "$conf"   # UNIT-PIN-RPM-MARK
    echo "release unit $unit: excluded ${#excl[@]} package version(s) of its members: ${excl[*]}"
  else
    echo "release unit $unit: the channels hold its members at no other version"
  fi
else
  lists=${UP_APT_LISTS:-/var/lib/apt/lists}
  prefs=${UP_APT_PREFS:-/etc/apt/preferences.d/90-release-unit}
  mkdir -p "$(dirname "$prefs")"; : > "$prefs"
  for src in "${!WANT[@]}"; do
    v=${WANT[$src]}
    mapfile -t names < <(cat "$lists"/*_Packages 2>/dev/null | awk -v s="$src" -v v="$v" '
      /^Package: /{p=$2} /^Source: /{q=$2} /^Version: /{w=$2}
      /^$/{ src=(q!=""?q:p); x=w; sub(/^[0-9]+:/,"",x); sub(/-[^-]*$/,"",x); if(src==s){print p, (x==v?"held":"other")}; p=q=w="" }
      END{ src=(q!=""?q:p); x=w; sub(/^[0-9]+:/,"",x); sub(/-[^-]*$/,"",x); if(p!="" && src==s){print p, (x==v?"held":"other")} }' | sort -u)
    [ -n "${names[*]}" ] || { echo "release unit: $src names no deb source here (a source name of the rpm side)"; continue; }
    printf '%s\n' "${names[@]}" | grep -q ' held$' || die "no channel holds $src at $v"
    pk=$(printf '%s\n' "${names[@]}" | awk '{print $1}' | sort -u | paste -sd' ' -)
    printf 'Package: %s\nPin: version %s*\nPin-Priority: 1001\n\n' "$pk" "$v" >> "$prefs"   # UNIT-PIN-DEB-MARK
    echo "release unit $unit: $src's packages pinned to $v: $pk"
  done
fi
