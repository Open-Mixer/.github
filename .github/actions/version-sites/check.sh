#!/bin/sh
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# check.sh [DIR]: do EVERY site that writes the repository's version name the same version?
# (owner 2026-12-07: "everything bumps and generates at the same time"; omx-dsp#190 raised to 0.35.0 and left
# include/omxdsp/omxdsp.h at 0.34.x, red on every arm: a version raise is ONE step.)
#
# The ONE declared list is DIR/version-sites.txt, read by two readers: this check (a repo's CI step) and ops devel-bump.py
# (the raise: it moves every listed site in the same edit and REFUSES, before writing, a site that does not name the old
# version). One site per line, TAB separated, '#' comments:
#   <file> <ERE>                      capture 1 is the whole version; the FIRST matching line of the file is the site
#   <file> <ERE> <ERE> <ERE>          three captures: major, minor, patch (a header's MAJOR/MINOR/PATCH macros)
# Each ERE matches a WHOLE line (^...$) and captures the number(s); EREs use the subset sed -E and Python re share. Generated files are not listed: a generated site cannot drift.
# This is the ONE copy: repositories call the action (Open-Mixer/.github/.github/actions/version-sites@openmixer-v1), never
# carry one. Exit 0 agree (prints the version), 1 disagree or a site unreadable.
dir=${1:-.}
list=$dir/version-sites.txt
[ -f "$list" ] || { echo "version-sites: $list is missing" >&2; exit 1; }
tab=$(printf '\t')
want= bad=0 n=0
while IFS= read -r line || [ -n "$line" ]; do
  case $line in ''|'#'*) continue ;; esac
  f=${line%%"$tab"*}
  rest=${line#*"$tab"}
  [ "$rest" != "$line" ] || { echo "version-sites: no TAB in: $line" >&2; bad=1; continue; }
  if [ ! -f "$dir/$f" ]; then echo "version-sites: $f is not a file" >&2; bad=1; continue; fi
  v=
  oldifs=$IFS
  IFS=$tab
  set -- $rest
  IFS=$oldifs
  if [ $# -eq 1 ]; then
    v=$(sed -nE "s/$1/\\1/p" "$dir/$f" | head -n 1)
  elif [ $# -eq 3 ]; then
    a=$(sed -nE "s/$1/\\1/p" "$dir/$f" | head -n 1)
    b=$(sed -nE "s/$2/\\1/p" "$dir/$f" | head -n 1)
    c=$(sed -nE "s/$3/\\1/p" "$dir/$f" | head -n 1)
    [ -n "$a" ] && [ -n "$b" ] && [ -n "$c" ] && v=$a.$b.$c
  else
    echo "version-sites: $f: want 1 or 3 patterns, got $#" >&2; bad=1; continue
  fi
  if [ -z "$v" ]; then echo "version-sites: $f: no version found by its pattern" >&2; bad=1; continue; fi
  n=$((n + 1))
  [ -n "$want" ] || want=$v
  if [ "$v" != "$want" ]; then echo "version-sites: $f names $v, the first site names $want" >&2; bad=1; fi
done < "$list"
[ "$n" -gt 0 ] || { echo "version-sites: no site in $list" >&2; exit 1; }
[ "$bad" -eq 0 ] || exit 1
echo "$want"
