#!/usr/bin/env bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# deps-render.sh: the dependency floors AND CEILINGS of a repository come from ONE file, packaging/deps.txt, and are
# rendered into every place that states one: the RPM spec's Requires, BuildRequires and Recommends, debian/control's
# Build-Depends and Depends, and the release-tag variables of the workflows.
#
#   render.sh --write [ROOT]      rewrite every floor to what deps.txt says
#   render.sh --check [ROOT]      refuse when any of them says something else (default)
#   render.sh --floor NAME [ROOT] print the floor of the dependency whose RPM name is NAME
#   render.sh --moved [ROOT]      print the relations each files-moved row renders (rpm: and deb: lines)
#   render.sh --self-test         each drift, planted in each file, must go red
#
# packaging/deps.txt, one dependency per line, blank and # lines ignored:
#   <rpm name>  <deb name>  <floor>  [<ceiling> | -]  [<VARIABLE>]
# VARIABLE names a workflow variable (env: VARIABLE: v<floor>) that pins the release tag of the same
# dependency. A dependency has a floor AND a ceiling (the house rule: below 1.0 the ceiling is the next minor, from 1.0
# the next major): the spec states `<name> >= floor` and `<name> < ceiling`, debian/control `(>= floor~)` and
# `(<< ceiling~)`. A ceiling that is not a version or not above the floor is refused; so is a spec or control file that
# does not state the ceiling or states another one. No exact pin is written.
# A FLOOR-ONLY row (no ceiling, or `-`; Open-Mixer/.github#102) is how a consumer declares one of OUR packages: the
# owner's rule is floors only on our packages, and a breaking release declares its own Breaks/Conflicts. It renders
# `>= floor` and no upper bound: a spec or control file that states a ceiling for it is drift, and --write removes it.
# Third-party rows keep their floor and ceiling as before.
# A FILES-MOVED row (Open-Mixer/.github#6) declares that a package of this repository now owns files another package
# shipped before a version:
#   moved:  <old rpm name>  <old deb name>  <version>
# The spec states `Conflicts: <old> < <version>` (Fedora packaging guidelines, Conflicts: files moved between packages;
# Obsoletes is for a package that is retired, not one that still ships), and debian/control `Breaks: <old> (<< <version>~)`
# and `Replaces: <old> (<< <version>~)` (Debian policy 7.6.1), on the stanza of the package that took the files: the
# packager places each line once (packaging is edited, never recreated; --moved prints them), and from then on its
# version is the row's: --check refuses a missing relation or another version, --write rewrites every version.
# A versioned requirement in the spec or the control file whose package deps.txt does not list is drift too.
# A repository with NO packaging/deps.txt renders nothing (the render is skipped), but the floors-only rule still runs
# on its spec, debian/control and workflow install lines: a ceiling there is refused, naming file, line and package
# (.github#146). Every ceiling form is refused on every package: `<`, `<=`, a rich `with ... <`, debian `<<` and `<=`,
# and an apt-get pin.
# And with deps.txt or without it, a CI install line installs only an OpenMixer package the packaging declares
# (installs.sh, .github#257): one refusal per line, naming the file, the line and the package.
set -euo pipefail

DEPS=packaging/deps.txt
# shellcheck source-path=SCRIPTDIR source=installs.sh
. "$(dirname "${BASH_SOURCE[0]}")/installs.sh"

load() { # <root>: fills RPM[] DEB[] FLOOR[] CEIL[] VAR[], and MVR[] MVD[] MVV[] (the files-moved rows), from deps.txt
  RPM=(); DEB=(); FLOOR=(); CEIL=(); VAR=(); MVR=(); MVD=(); MVV=()
  local f="$1/$DEPS" r d v c x y
  [ -f "$f" ] || { echo "deps-render: $f is missing" >&2; return 1; }
  while read -r r d v c x y; do
    case "$r" in ''|'#'*) continue ;; esac
    if [ "$r" = moved: ]; then # moved: <old rpm> <old deb> <version>
      [ -z "$x$y" ] || { echo "deps-render: $DEPS: moved: '$d' takes <rpm name> <deb name> <version> and nothing else" >&2; return 1; }
      [[ "$c" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "deps-render: $DEPS: moved: '$d' has no numeric version ('$c')" >&2; return 1; }
      MVR+=("$d"); MVD+=("$v"); MVV+=("$c"); continue
    fi
    # floor-only: no ceiling, `-`, or the 4th field is already the VARIABLE
    if [ "$c" = - ]; then c=""; elif [ -z "$x" ] && [[ "$c" =~ ^[A-Z_][A-Z0-9_]*$ ]]; then x="$c"; c=""; fi
    [[ "$v" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "deps-render: $DEPS: '$r' has no numeric floor ('$v')" >&2; return 1; }
    [ -n "$d" ] || { echo "deps-render: $DEPS: '$r' has no deb name" >&2; return 1; }
    if [ -n "$c" ]; then
    [[ "$c" =~ ^[0-9]+(\.[0-9]+)*$ ]] || { echo "deps-render: $DEPS: '$r' has no numeric ceiling ('$c')" >&2; return 1; }
    [ "$(printf '%s\n%s\n' "$v" "$c" | sort -V | head -n1)" = "$v" ] && [ "$v" != "$c" ] ||
      { echo "deps-render: $DEPS: the ceiling of '$r' ($c) is not above its floor ($v)" >&2; return 1; }
    fi
    RPM+=("$r"); DEB+=("$d"); FLOOR+=("$v"); CEIL+=("$c"); VAR+=("${x:-}")
  done < "$f"
  [ "${#RPM[@]}" -gt 0 ] || [ "${#MVR[@]}" -gt 0 ] || { echo "deps-render: $f lists no dependency" >&2; return 1; }
}

esc() { printf '%s' "$1" | sed 's/[.+*?^$\[\]/\\&/g'; }

# the files of each kind that exist in the tree
spec_files()  { ls "$1"/packaging/*.spec 2>/dev/null || true; }
wf_files()    { ls "$1"/.github/workflows/*.yml 2>/dev/null || true; }

# lines of a spec that state a versioned requirement: "<name> >= <floor>" after Requires:, BuildRequires: or Recommends:
spec_names() { grep -E '^(Build)?(Requires|Recommends):' "$1" | grep -oE '[A-Za-z0-9_.+()-]+ *>= *[0-9][0-9.]*' | sed 's/ *>=.*//' || true; }
# debian/control: a field continues on every following line that starts with white space (comment lines are skipped);
# ctl_fields prints each dependency field as ONE line, so every reader below sees a dependency wherever it is written
DEPF='Build-Depends(-Indep|-Arch)?|Depends|Pre-Depends|Recommends'
# the fields a files-moved row renders into
RELF='Breaks|Replaces'
ctl_fields() { ctl_fields_of "$DEPF" "$1"; }
ctl_fields_of() { awk -v re="^($1):" '
  /^#/ { next }
  /^[ \t]/ { if (inf) cur = cur " " $0; next }
  { if (inf) print cur; inf = ($0 ~ re); cur = inf ? $0 : "" }
  END { if (inf) print cur }' "$2"; }
# the same field extent for sed -i: runs the sed commands $1 on the header and continuation lines of a dependency field
# (ctl_sed_of: of the fields the extended regex $1 names)
ctl_sed() { ctl_sed_of "$DEPF" "$1"; }
ctl_sed_of() { sed -i -E "/^($1):/{x;s/.*/1/;x;b r}
/^[^[:space:]]/{x;s/.*//;x;b}
x;/1/{x;b r};x;b
:r
$2" "$ctl"; }
# the Debian floor form is `(>= 1.2.3~)`: the `~` is part of it
ctl_names()  { ctl_fields "$1" | grep -oE '[a-z0-9.+-]+ \(>= [0-9][0-9.]*~?\)' | sed 's/ .*//' || true; }

# in_list <name> <list...>: 0 when the name is one of the list
in_list() { local x="$1" e; shift; for e in "$@"; do [ "$e" = "$x" ] && return 0; done; return 1; }

# ctl_dep_lines <ctl>: every RAW line of a dependency field as NR<TAB>R-or-dash<TAB>text (R on a Recommends field), so a
# refusal names the line it is on, not the field's first line
ctl_dep_lines() { awk '
  /^#/ { next }
  /^[ \t]/ { if (inf) printf "%d\t%s\t%s\n", NR, rec, $0; next }
  { inf = ($0 ~ /^(Build-Depends(-Indep|-Arch)?|Depends|Pre-Depends|Recommends):/); rec = ($0 ~ /^Recommends:/) ? "R" : "-"
    if (inf) printf "%d\t%s\t%s\n", NR, rec, $0 }' "$1"; }

# ceilings <root>: the floors-only rule (.github#146). A ceiling is refused on EVERY package, listed by deps.txt or not,
# wherever a dependency is written: the spec's Requires, BuildRequires and Recommends (plain or inside a rich
# dependency), debian/control's dependency fields, and the install lines of the workflows (dnf, yum, apt-get). One
# refusal per line, each naming the file, the line and the package. A listed third-party row keeps the ceiling its
# row declares: the loop in run checks that. Run as $(ceilings), so a grep that finds nothing is not a failure.
ceilings() {
  set +e; set +o pipefail
  local root="$1" f rel ln line name op rec text names
  for f in $(spec_files "$root"); do
    rel="${f#"$root"/}"
    while IFS=: read -r ln line; do
      while read -r name op; do
        case "$op" in
          '<='|'=<') echo "deps-render: $rel:$ln: $name: a <= ceiling: floors only" ;;
          *) if [[ "$line" == Recommends:* ]]; then echo "deps-render: $rel:$ln: $name: a ceiling in a Recommends: Recommends carries floors only"
             elif ! in_list "$name" "${RPM[@]}"; then echo "deps-render: $rel:$ln: $name: a ceiling on a package $DEPS does not list: floors only"; fi ;;
        esac
      done < <(printf '%s\n' "$line" | grep -oE '[A-Za-z0-9_.+-]+(\([^)]*\))? *(<=|=<|<)' | sed -E 's/ *(<=|=<|<)$/ \1/')
    done < <(grep -nE '^(Build)?(Requires|Recommends):' "$f")
  done
  if [ -f "$root/debian/control" ]; then
    while IFS=$'\t' read -r ln rec text; do
      while read -r name op; do
        case "$op" in
          '<=') echo "deps-render: debian/control:$ln: $name: a <= ceiling: floors only" ;;
          *) if [ "$rec" = R ]; then echo "deps-render: debian/control:$ln: $name: a ceiling in a Recommends: Recommends carries floors only"
             elif ! in_list "$name" "${DEB[@]}"; then echo "deps-render: debian/control:$ln: $name: a ceiling on a package $DEPS does not list: floors only"; fi ;;
        esac
      done < <(printf '%s\n' "$text" | grep -oE '[A-Za-z0-9.+-]+ \(<+=?' | sed -E 's/ \(/ /')
    done < <(ctl_dep_lines "$root/debian/control")
  fi
  for f in $(wf_files "$root"); do
    rel="${f#"$root"/}"
    while IFS=: read -r ln line; do
      # a ceiling of dnf or yum (name < v, 'name <= v') or of apt-get ((<< v), (<= v)): a name then an operator then a digit
      names="$( { printf '%s\n' "$line" | grep -oE '[A-Za-z0-9_.+-]+(\([^)]*\))? *<=? *[0-9]' | sed -E 's/ *<=? *[0-9]$//'
                  printf '%s\n' "$line" | grep -oE '[A-Za-z0-9.+-]+ \(<+=?' | sed -E 's/ \(.*$//'; } )"
      for name in $names; do echo "deps-render: $rel:$ln: $name: a ceiling in an install line: floors only"; done
      # an apt-get install pin (name=1.2 or name=1.*) is a ceiling too; dnf's --setopt=retries=10 is not an apt pin
      if printf '%s\n' "$line" | grep -qE '\b(apt-get|apt) .*\binstall\b'; then
        names="$(printf '%s\n' "$line" | grep -oE "(^|[[:space:]'\"])[A-Za-z][A-Za-z0-9.+-]*=[0-9][^[:space:]'\"]*" | sed -E "s/^[[:space:]'\"]//; s/=.*//")"
        for name in $names; do echo "deps-render: $rel:$ln: $name: a version pin in an apt-get install line: floors only"; done
      fi
    done < <(grep -nE '\b(dnf5?|yum|apt-get|apt) .*\binstall\b' "$f")
  done
  return 0
}

run() { # <mode> <root>
  local mode="$1" root="$2" i n bad=0 f e spec ctl cf
  if [ ! -f "$root/$DEPS" ]; then
    # no deps.txt (.github#146): there is no floor to render, so the render is skipped, but the floors-only rule is not
    [ "$mode" = write ] && { echo "deps-render: $root/$DEPS is missing: there is no floor to write" >&2; return 1; }
    RPM=(); DEB=()
    local out ins; out="$(ceilings "$root")"; ins="$(undeclared_installs "$root")"
    [ -z "$out" ] || printf '%s\n' "$out" >&2
    [ -z "$ins" ] || printf '%s\n' "$ins" >&2
    [ -z "$out$ins" ] || return 1
    [ "$mode" = check ] && echo "deps-render: no $DEPS: nothing rendered; no spec, debian/control or workflow install line carries a ceiling; every OpenMixer package an install line names is declared"
    return 0
  fi
  load "$root" || return 1
  ctl="$root/debian/control"
  for i in "${!RPM[@]}"; do
    n="${RPM[$i]}"
    # spec
    local seen=0
    for f in $(spec_files "$root"); do
      e="$(esc "$n")"
      if grep -qE "^(Build)?(Requires|Recommends):.*[ ,]$e *>= *[0-9]" "$f"; then seen=1
        if [ "$mode" = write ]; then sed -i -E "/^(Build)?(Requires|Recommends):/ s/([ ,]$e *>= *)[0-9][0-9.]*/\1${FLOOR[$i]}/" "$f"
        elif grep -E "^(Build)?(Requires|Recommends):" "$f" | grep -E "[ ,]$e *>= *[0-9]" | grep -qvE "[ ,]$e *>= *${FLOOR[$i]}( |,|\$)"; then
          echo "deps-render: $f states $n at a floor other than ${FLOOR[$i]}" >&2; bad=1; fi
      fi
    done
    [ "$seen" = 1 ] || { echo "deps-render: no spec in packaging/ requires $n >= ${FLOOR[$i]}" >&2; bad=1; }
    # spec ceiling: a `< ceiling` on the same package, at least one, and every one the same; none on a floor-only row
    local cseen=0
    if [ -z "${CEIL[$i]}" ]; then
      for f in $(spec_files "$root"); do
        e="$(esc "$n")"
        if grep -qE "^(Build)?(Requires|Recommends):.*[ ,]$e *< *[0-9]" "$f"; then
          if [ "$mode" = write ]; then
            sed -i -E "/^(Build)?(Requires|Recommends): *$e *< *[0-9][0-9.]* *\$/d; /^(Build)?(Requires|Recommends):/ s/,? *$e *< *[0-9][0-9.]*//" "$f"
          else echo "deps-render: $f states a ceiling for $n, which $DEPS declares floor-only" >&2; bad=1; fi
        fi
      done
    else
    for f in $(spec_files "$root"); do
      e="$(esc "$n")"
      if grep -qE "^(Build)?(Requires|Recommends):.*[ ,]$e *< *[0-9]" "$f"; then cseen=1
        if [ "$mode" = write ]; then sed -i -E "/^(Build)?(Requires|Recommends):/ s/([ ,]$e *< *)[0-9][0-9.]*/\1${CEIL[$i]}/" "$f"
        elif grep -E "^(Build)?(Requires|Recommends):" "$f" | grep -E "[ ,]$e *< *[0-9]" | grep -qvE "[ ,]$e *< *${CEIL[$i]}( |,|\$)"; then
          echo "deps-render: $f states $n below a ceiling other than ${CEIL[$i]}" >&2; bad=1; fi
      fi
    done
    [ "$cseen" = 1 ] || { echo "deps-render: no spec in packaging/ requires $n < ${CEIL[$i]}: a dependency needs a ceiling" >&2; bad=1; }
    fi
    # control
    if [ -f "$ctl" ]; then
      e="$(esc "${DEB[$i]}")"; cf="$(ctl_fields "$ctl")"
      if grep -qE "^(Build-Depends(-Indep|-Arch)?|Depends|Pre-Depends|Recommends):.*$e \(>= [0-9]" <<<"$cf"; then
        if [ "$mode" = write ]; then ctl_sed "s/($e \(>= )[0-9][0-9.]*/\1${FLOOR[$i]}/g"
        elif grep -E "^(Build-Depends(-Indep|-Arch)?|Depends|Pre-Depends|Recommends):" <<<"$cf" | grep -oE "$e \(>= [0-9][0-9.]*~?\)" | sed 's/~//' | grep -qvxF "${DEB[$i]} (>= ${FLOOR[$i]})"; then
          echo "deps-render: debian/control states ${DEB[$i]} at a floor other than ${FLOOR[$i]}" >&2; bad=1; fi
      else echo "deps-render: debian/control has no ${DEB[$i]} (>= ${FLOOR[$i]})" >&2; bad=1; fi
      if [ -z "${CEIL[$i]}" ]; then
        if grep -qE "^(Build-Depends(-Indep|-Arch)?|Depends|Pre-Depends|Recommends):.*$e \(<< [0-9]" <<<"$cf"; then
          if [ "$mode" = write ]; then
            ctl_sed "s/, *$e \(<< [0-9][0-9.]*~?\)//g; s/$e \(<< [0-9][0-9.]*~?\), *//g;"
          else echo "deps-render: debian/control states a ceiling for ${DEB[$i]}, which $DEPS declares floor-only" >&2; bad=1; fi
        fi
      elif grep -qE "^(Build-Depends(-Indep|-Arch)?|Depends|Pre-Depends|Recommends):.*$e \(<< [0-9]" <<<"$cf"; then
        if [ "$mode" = write ]; then ctl_sed "s/($e \(<< )[0-9][0-9.]*/\1${CEIL[$i]}/g"
        elif grep -E "^(Build-Depends(-Indep|-Arch)?|Depends|Pre-Depends|Recommends):" <<<"$cf" | grep -oE "$e \(<< [0-9][0-9.]*~?\)" | sed 's/~//' | grep -qvxF "${DEB[$i]} (<< ${CEIL[$i]})"; then
          echo "deps-render: debian/control states ${DEB[$i]} below a ceiling other than ${CEIL[$i]}" >&2; bad=1; fi
      else echo "deps-render: debian/control has no ${DEB[$i]} (<< ${CEIL[$i]}): a dependency needs a ceiling" >&2; bad=1; fi
    else echo "deps-render: $ctl is missing" >&2; bad=1; fi
    # workflow release-tag variable
    if [ -n "${VAR[$i]}" ]; then
      local wseen=0
      for f in $(wf_files "$root"); do
        if grep -qE "^[[:space:]]*${VAR[$i]}: *v[0-9]" "$f"; then wseen=1
          if [ "$mode" = write ]; then sed -i -E "s/^([[:space:]]*${VAR[$i]}: *v)[0-9][0-9.]*/\1${FLOOR[$i]}/" "$f"
          elif grep -E "^[[:space:]]*${VAR[$i]}: *v" "$f" | grep -qvE "v${FLOOR[$i]}[[:space:]]*(#.*)?\$"; then
            echo "deps-render: $f pins ${VAR[$i]} at a tag other than v${FLOOR[$i]}" >&2; bad=1; fi
        fi
      done
      [ "$wseen" = 1 ] || { echo "deps-render: no workflow sets ${VAR[$i]}: v${FLOOR[$i]}" >&2; bad=1; }
    fi
  done
  # files-moved rows (.github#6): the spec's Conflicts, the control's Breaks and Replaces, each at the row's version
  local fld rf
  [ -f "$ctl" ] && rf="$(ctl_fields_of "$RELF" "$ctl")"
  for i in "${!MVR[@]}"; do
    n="${MVR[$i]}"; e="$(esc "$n")"; seen=0
    for f in $(spec_files "$root"); do
      if grep -qE "^Conflicts:.*[ ,]$e *< *[0-9]" "$f"; then seen=1
        if [ "$mode" = write ]; then sed -i -E "/^Conflicts:/ s/([ ,]$e *< *)[0-9][0-9.]*/\1${MVV[$i]}/" "$f"
        elif grep -E "^Conflicts:" "$f" | grep -E "[ ,]$e *< *[0-9]" | grep -qvE "[ ,]$e *< *${MVV[$i]}( |,|\$)"; then
          echo "deps-render: $f states Conflicts: $n at a version other than ${MVV[$i]}" >&2; bad=1; fi
      fi
    done
    [ "$seen" = 1 ] || { echo "deps-render: no spec in packaging/ states Conflicts: $n < ${MVV[$i]} ($DEPS: moved:)" >&2; bad=1; }
    [ -f "$ctl" ] || continue
    e="$(esc "${MVD[$i]}")"
    for fld in Breaks Replaces; do
      if grep -qE "^$fld:.*[ ,]$e \(<< [0-9]" <<<"$rf"; then
        if [ "$mode" = write ]; then ctl_sed_of "$fld" "s/([ ,]$e \(<< )[0-9][0-9.]*/\1${MVV[$i]}/g"
        elif grep -E "^$fld:" <<<"$rf" | grep -oE "[ ,]$e \(<< [0-9][0-9.]*~?\)" | sed 's/~//; s/^[ ,]//' | grep -qvxF "${MVD[$i]} (<< ${MVV[$i]})"; then
          echo "deps-render: debian/control states $fld: ${MVD[$i]} at a version other than ${MVV[$i]}" >&2; bad=1; fi
      else echo "deps-render: debian/control has no $fld: ${MVD[$i]} (<< ${MVV[$i]}~) ($DEPS: moved:)" >&2; bad=1; fi
    done
  done
  # a versioned requirement deps.txt does not list
  local names
  for f in $(spec_files "$root"); do
    for n in $(spec_names "$f"); do
      case " ${RPM[*]} " in *" $n "*) ;; *) echo "deps-render: $f requires $n with a floor deps.txt does not list" >&2; bad=1 ;; esac
    done
  done
  if [ -f "$ctl" ]; then
    for n in $(ctl_names "$ctl"); do
      case " ${DEB[*]} " in *" $n "*) ;; *) echo "deps-render: debian/control requires $n with a floor deps.txt does not list" >&2; bad=1 ;; esac
    done
  fi
  # floors only (.github#146): a ceiling is refused by name, file and line, listed by deps.txt or not, wherever it is
  # written; a Recommends is a FLOOR row too (ruling a), so a ceiling in one is refused there as well
  local out; out="$(ceilings "$root")"
  if [ -n "$out" ]; then printf '%s\n' "$out" >&2; bad=1; fi
  # an OpenMixer package installed by hand is one the packaging declares (installs.sh, .github#257)
  out="$(undeclared_installs "$root")"
  if [ -n "$out" ]; then printf '%s\n' "$out" >&2; bad=1; fi
  [ "$bad" = 0 ] || return 1
  [ "$mode" = check ] && echo "deps-render: spec, debian/control and workflows carry the floors of $DEPS"
  return 0
}

if [ "${1:-}" = --self-test ]; then
  S="$(mktemp -d)"; trap 'rm -rf "$S"' EXIT
  fail=0
  mk() { rm -rf "$S/t"; mkdir -p "$S/t/packaging" "$S/t/debian" "$S/t/.github/workflows"
    printf '# test\nlib-devel  libx-dev  1.2.0  2  LIB_REF\nother      libother 0.4.0  0.5\nown-devel  libown-dev 0.3.0\nownb  libownb  1.4  -  OWNB_REF\nownc  libownc  2.1  OWNC_REF\n' > "$S/t/$DEPS"
    printf 'Name: t\nBuildRequires: gcc\nBuildRequires: lib-devel >= 1.2.0\nBuildRequires: lib-devel < 2\nBuildRequires: other >= 0.4.0\nBuildRequires: other < 0.5\nRequires: lib-devel >= 1.2.0\nRequires: lib-devel < 2\nBuildRequires: own-devel >= 0.3.0\nRequires: ownb >= 1.4\nRequires: ownc >= 2.1\n' > "$S/t/packaging/t.spec"
    printf 'Source: t\nBuild-Depends: debhelper-compat (= 13), libx-dev (>= 1.2.0~), libx-dev (<< 2~), libother (>= 0.4.0~), libother (<< 0.5~), libown-dev (>= 0.3.0~)\n\nPackage: t\nDepends: libx-dev (>= 1.2.0~), libx-dev (<< 2~), libownb (>= 1.4~), libownc (>= 2.1~), ${misc:Depends}\n' > "$S/t/debian/control"
    printf 'env:\n  LIB_REF: v1.2.0\n  OWNB_REF: v1.4\n  OWNC_REF: v2.1\n' > "$S/t/.github/workflows/ci.yml"; }
  # <name> <file> <sed expression that plants the drift>
  sab() { mk; sed -i -E "$3" "$S/t/$2"
    if run check "$S/t" >/dev/null 2>&1; then echo "SABOTAGE $1: STAYED GREEN"; fail=1; else echo "SABOTAGE $1: red"; fi; }
  mk; run check "$S/t" >/dev/null || { echo "self-test: the clean tree is not green" >&2; exit 1; }
  sab spec-requires      packaging/t.spec '/^Requires:/ s/1\.2\.0/0.9.0/'
  sab spec-buildrequires packaging/t.spec '/^BuildRequires: lib/ s/1\.2\.0/1.3.0/'
  sab spec-second-dep    packaging/t.spec '/^BuildRequires: other/ s/0\.4\.0/0.1.0/'
  sab spec-unlisted      packaging/t.spec '$a BuildRequires: extra >= 2.0'
  sab control-build      debian/control   '/^Build-Depends/ s/libx-dev \(>= 1\.2\.0~\)/libx-dev (>= 1.0.0~)/'
  sab control-depends    debian/control   '/^Depends/ s/>= 1\.2\.0/>= 1.1.0/'
  sab control-unlisted   debian/control   '/^Depends/ s/libx-dev \(>=/libz (>= 3.0), libx-dev (>=/'
  sab control-gone       debian/control   's/libother \(>= 0\.4\.0~\), //'
  sab workflow-tag       .github/workflows/ci.yml 's/v1\.2\.0/v1.1.0/'
  sab workflow-gone      .github/workflows/ci.yml 's/LIB_REF/OTHER_REF/'
  sab deps-floor         packaging/deps.txt 's/^lib-devel( +libx-dev +)1\.2\.0/lib-devel\11.5.0/'
  sab deps-no-ceiling    packaging/deps.txt 's/^(other +libother +0\.4\.0) +0\.5/\1/'
  sab deps-ceiling-below-floor packaging/deps.txt 's/^(other +libother +0\.4\.0) +0\.5/\1 0.3/'
  sab deps-ceiling-not-number  packaging/deps.txt 's/^(other +libother +0\.4\.0) +0\.5/\1 next/'
  sab spec-no-ceiling    packaging/t.spec '/^BuildRequires: other < /d'
  sab spec-ceiling-differs packaging/t.spec '/^Requires: lib-devel </ s/2/3/'
  sab control-no-ceiling debian/control   's/, libother \(<< 0\.5~\)//'
  sab control-ceiling-differs debian/control '/^Depends/ s/<< 2~/<< 5~/'
  # the Debian floor form carries a `~` (`(>= 1.2.3~)`): an unlisted dependency written that way is drift too
  sab control-unlisted-tilde   debian/control   '/^Depends/ s/libx-dev \(>=/libz (>= 3.0~), libx-dev (>=/'
  # floors only: a `<=` ceiling is refused, in the spec and in the control file, listed package or not
  sab spec-le-ceiling          packaging/t.spec '$a Requires: ownb <= 2'
  sab spec-le-ceiling-listed   packaging/t.spec 's/^Requires: lib-devel < 2/Requires: lib-devel <= 2/'
  sab control-le-ceiling       debian/control   '/^Depends/ s/libownb \(>= 1\.4~\)/libownb (>= 1.4~), libownb (<= 3~)/'
  # a field continues on every following line that starts with white space: a dependency there is read
  sab control-continued-unlisted debian/control 's/libown-dev \(>= 0\.3\.0~\)/libown-dev (>= 0.3.0~),\n libextra (>= 1.0~)/'
  sab control-continued-le       debian/control 's/libown-dev \(>= 0\.3\.0~\)/libown-dev (>= 0.3.0~),\n libownb (<= 1~)/'
  sab control-continued-floor    debian/control 's/, libown-dev \(>= 0\.3\.0~\)/,\n libown-dev (>= 0.2.0~)/'
  # ... and the same tree written with continuation lines, all floors true, is GREEN (no false red)
  mk; sed -i -E 's/, libother \(>= 0\.4\.0~\), libother \(<< 0\.5~\), libown-dev \(>= 0\.3\.0~\)/,\n libother (>= 0.4.0~), libother (<< 0.5~),\n libown-dev (>= 0.3.0~)/' "$S/t/debian/control"
  if run check "$S/t" >/dev/null 2>&1; then echo "continued fields, true floors: green"; else echo "continued fields, true floors: FALSE RED"; fail=1; fi
  # --write reaches a floor on a continuation line too
  sed -i 's/libother (>= 0\.4\.0~)/libother (>= 0.1.0~)/' "$S/t/debian/control"
  run write "$S/t" >/dev/null 2>&1 || true
  if run check "$S/t" >/dev/null 2>&1; then echo "WRITE repairs a continued floor: ok"; else echo "WRITE left a continued floor"; fail=1; fi
  # every dependency field is read, not only Depends and Build-Depends
  sab control-recommends-le    debian/control   '$a Recommends: libownb (<= 3~)'
  sab control-indep-unlisted   debian/control   '1a Build-Depends-Indep: libextra (>= 1.0~)'
  # a FLOOR-ONLY row (our own packages, .github#102): '>= floor' and no upper bound anywhere
  sab floor-only-floor-drift   packaging/t.spec '/^Requires: ownb/ s/1\.4/1.3/'
  sab floor-only-spec-ceiling  packaging/t.spec '$a Requires: ownb < 2'
  sab floor-only-ctl-ceiling   debian/control   '/^Depends/ s/libownc \(>= 2\.1~\)/libownc (>= 2.1~), libownc (<< 3~)/'
  sab floor-only-ctl-gone      debian/control   's/, libown-dev \(>= 0\.3\.0~\)//'
  sab floor-only-tag           .github/workflows/ci.yml 's/OWNC_REF: v2\.1/OWNC_REF: v2.0/'
  # --write puts every drifted file right, and a second check is green
  mk; sed -i 's/1\.2\.0/0.5.0/' "$S/t/packaging/t.spec" "$S/t/debian/control" "$S/t/.github/workflows/ci.yml"
  printf 'Requires: ownb < 2\n' >> "$S/t/packaging/t.spec"; sed -i 's/libownc (>= 2.1~)/libownc (>= 2.1~), libownc (<< 3~)/' "$S/t/debian/control"
  run write "$S/t" >/dev/null 2>&1 || true
  if run check "$S/t" >/dev/null 2>&1; then echo "WRITE repairs every file: ok"; else echo "WRITE left drift"; fail=1; fi
  # Recommends are FLOOR rows (ruling a): a spec or control Recommends floor is read like Requires and Depends, listed
  # or refused by name; a Recommends that states a ceiling is refused, listed package or not
  mkrec() { # [listed]: a package of ours (floor-only row) that a spec and a control Recommends
    rm -rf "$S/r"; mkdir -p "$S/r/packaging" "$S/r/debian"
    printf '# test\nlib-devel  libx-dev  1.2.0  2\n' > "$S/r/$DEPS"
    if [ "${1:-}" = listed ]; then printf 'omx-clap-host  omx-clap-host  0.32.5\n' >> "$S/r/$DEPS"; fi
    printf 'Name: r\nRequires: lib-devel >= 1.2.0\nRequires: lib-devel < 2\nRecommends: omx-clap-host >= 0.32.5\n' > "$S/r/packaging/r.spec"
    printf 'Source: r\nBuild-Depends: debhelper-compat (= 13), libx-dev (>= 1.2.0~), libx-dev (<< 2~)\n\nPackage: r\nDepends: libx-dev (>= 1.2.0~), libx-dev (<< 2~)\nRecommends: omx-clap-host (>= 0.32.5~)\n' > "$S/r/debian/control"; }
  mkceil() { # a third-party row (floor and ceiling) that a Recommends floor names, the ceiling stated by Requires and Depends
    rm -rf "$S/c"; mkdir -p "$S/c/packaging" "$S/c/debian"
    printf '# test\nlib-devel  libx-dev  1.2.0  2\nlibx-rec  libx-rec-dev  1.0  2\n' > "$S/c/$DEPS"
    printf 'Name: c\nRequires: lib-devel >= 1.2.0\nRequires: lib-devel < 2\nRequires: libx-rec < 2\nRecommends: libx-rec >= 1.0\n' > "$S/c/packaging/c.spec"
    printf 'Source: c\nBuild-Depends: debhelper-compat (= 13), libx-dev (>= 1.2.0~), libx-dev (<< 2~), libx-rec-dev (>= 1.0~), libx-rec-dev (<< 2~)\n\nPackage: c\nDepends: libx-dev (>= 1.2.0~), libx-dev (<< 2~), libx-rec-dev (>= 1.0~), libx-rec-dev (<< 2~)\n' > "$S/c/debian/control"; }
  mkrec
  if run check "$S/r" >"$S/err" 2>&1; then echo "recommends unlisted floor: STAYED GREEN"; fail=1
  elif grep -q 'omx-clap-host' "$S/err"; then echo "recommends unlisted floor: red, by name"
  else echo "recommends unlisted floor: red, NOT BY NAME"; fail=1; fi
  mkrec listed
  if run check "$S/r" >/dev/null 2>&1; then echo "recommends listed floor: green"; else echo "recommends listed floor: FALSE RED"; fail=1; fi
  mkceil
  if run check "$S/c" >/dev/null 2>&1; then echo "recommends third-party floor with its ceiling: green"; else echo "recommends third-party floor with its ceiling: FALSE RED"; fail=1; fi
  # a repository WITHOUT packaging/deps.txt (.github#146): nothing is rendered, but no ceiling is carried by its spec,
  # its debian/control or its workflow install lines, and a refusal names the file, the line and the package
  mknodeps() { rm -rf "$S/n"; mkdir -p "$S/n/packaging" "$S/n/debian" "$S/n/.github/workflows"
    printf 'Name: n\nBuildRequires: gcc\nRequires: omx-contract >= 3.19\n' > "$S/n/packaging/n.spec"
    printf 'Source: n\nBuild-Depends: debhelper-compat (= 13), libomx-contract-dev (>= 3.19~)\n\nPackage: n\nDepends: libomx-contract-dev (>= 3.19~), ${misc:Depends}\n' > "$S/n/debian/control"
    printf 'jobs:\n  t:\n    steps:\n      - run: dnf install -y --setopt=retries=10 %s\n      - run: apt-get install -y -o Acquire::Retries=3 libomx-contract-dev\n' "'omx-contract >= 3.19'" > "$S/n/.github/workflows/ci.yml"; }
  # refused <package> <file> <line appended to it>: must go red, and the refusal names that file, that line, that package
  refused() { mknodeps; printf '%s\n' "$3" >> "$S/n/$2"
    local ln out; ln="$(wc -l < "$S/n/$2")"
    if out="$(run check "$S/n" 2>&1)"; then echo "SABOTAGE $1 in $2: STAYED GREEN"; fail=1; return; fi
    if grep -qF "$2:$ln: $1" <<<"$out"; then echo "no deps.txt, $1 in $2:$ln: red, by name"
    else echo "no deps.txt, $1 in $2:$ln: red, NOT BY NAME"; echo "    ${out//$'\n'/$'\n    '}"; fail=1; fi; }
  mknodeps
  if run check "$S/n" >/dev/null 2>&1; then echo "no deps.txt, floors only: green"; else echo "no deps.txt, floors only: FALSE RED"; fail=1; fi
  refused omx-contract         packaging/n.spec  'Requires: (omx-contract >= 3.19 with omx-contract < 4)'
  refused omx-contract         packaging/n.spec  'Requires: omx-contract < 4'
  refused omx-contract         packaging/n.spec  'Requires: omx-contract <= 4'
  refused libomx-contract-dev  debian/control    'Depends: libomx-contract-dev (<< 4~)'
  refused libomx-contract-dev  debian/control    'Depends: libomx-contract-dev (<= 4~)'
  refused libomx-contract-dev  debian/control    ' libomx-contract-dev (<< 4~)'
  refused omx-contract         .github/workflows/ci.yml "      - run: dnf install -y 'omx-contract < 4'"
  refused libomx-contract-dev  .github/workflows/ci.yml "      - run: apt-get install -y 'libomx-contract-dev (<< 4~)'"
  refused libomx-contract-dev  .github/workflows/ci.yml "      - run: apt-get install -y libomx-contract-dev=3.19.*"
  refused libomx-contract-dev  .github/workflows/ci.yml "      - run: apt-get install -y libomx-contract-dev=3.19.0"
  # a provides-form name carries its suffix in parentheses (pkgconfig(clap), perl(Foo)): the ceiling is seen on it
  refused 'pkgconfig(clap)'    packaging/n.spec  'BuildRequires: (pkgconfig(clap) >= 1.2.10 with pkgconfig(clap) < 2)'
  refused 'perl(Foo)'          packaging/n.spec  'Requires: perl(Foo) < 2'
  refused 'pkgconfig(clap)'    .github/workflows/ci.yml "      - run: dnf install -y 'pkgconfig(clap) < 2'"
  mknodeps; printf 'BuildRequires: pkgconfig(clap) >= 1.2.10\n' >> "$S/n/packaging/n.spec"
  if run check "$S/n" >/dev/null 2>&1; then echo "no deps.txt, provides floor only: green"; else echo "no deps.txt, provides floor only: FALSE RED"; fail=1; fi
  # planted on the listed tree: each must go red
  srec() { mkrec listed; sed -i -E "$3" "$S/r/$2"
    if run check "$S/r" >/dev/null 2>&1; then echo "SABOTAGE $1: STAYED GREEN"; fail=1; else echo "SABOTAGE $1: red"; fi; }
  srec recommends-spec-floor-drift   packaging/r.spec '/^Recommends:/ s/0\.32\.5/0.30.0/'
  srec recommends-spec-ceiling-floor-only packaging/r.spec '$a Recommends: omx-clap-host < 1'
  srec recommends-control-ceiling-floor-only debian/control '/^Recommends:/ s/\(>= 0\.32\.5~\)/(>= 0.32.5~), omx-clap-host (<< 1~)/'
  srec recommends-spec-unlisted      packaging/r.spec '$a Recommends: extra-rec >= 2.0'
  # planted on the third-party tree: a Recommends ceiling is refused although the row lists a ceiling
  sabc() { mkceil; sed -i -E "$3" "$S/c/$2"
    if run check "$S/c" >/dev/null 2>&1; then echo "SABOTAGE $1: STAYED GREEN"; fail=1; else echo "SABOTAGE $1: red"; fi; }
  sabc recommends-spec-ceiling-listed    packaging/c.spec '$a Recommends: libx-rec < 2'
  sabc recommends-control-ceiling-listed debian/control   '$a Recommends: libx-rec-dev (<< 2~)'
  # a FILES-MOVED row (Open-Mixer/.github#6): this package now owns files <old> shipped before <version>. The spec
  # states `Conflicts: <old> < <version>` (Fedora: files moved between packages; Obsoletes is for a retired package),
  # debian/control `Breaks:` and `Replaces: <old> (<< <version>~)` (Debian policy 7.6.1), each at the row's version
  mkmv() { rm -rf "$S/m"; mkdir -p "$S/m/packaging" "$S/m/debian"
    printf '# test\nlib-devel  libx-dev  1.2.0  2\nmoved:  old-contract  old-contract  0.21.0\nmoved:  oldlib  liboldlib0  1.4\n' > "$S/m/$DEPS"
    printf 'Name: m\nRequires: lib-devel >= 1.2.0\nRequires: lib-devel < 2\nConflicts: old-contract < 0.21.0\n\n%%package -n newlib\nConflicts: oldlib < 1.4\n' > "$S/m/packaging/m.spec"
    printf 'Source: m\nBuild-Depends: debhelper-compat (= 13), libx-dev (>= 1.2.0~), libx-dev (<< 2~)\n\nPackage: m\nDepends: libx-dev (>= 1.2.0~), libx-dev (<< 2~)\nBreaks: old-contract (<< 0.21.0~)\nReplaces: old-contract (<< 0.21.0~)\n\nPackage: newlib0\nBreaks: foo (<< 1~),\n liboldlib0 (<< 1.4~)\nReplaces: liboldlib0 (<< 1.4~)\n' > "$S/m/debian/control"; }
  # smv <name> <file> <sed expression> <text the refusal must carry>: red, and red for THAT reason
  smv() { mkmv; sed -i -E "$3" "$S/m/$2"; local out
    if out="$(run check "$S/m" 2>&1)"; then echo "SABOTAGE moved $1: STAYED GREEN"; fail=1
    elif grep -qF -- "$4" <<<"$out"; then echo "SABOTAGE moved $1: red, by name"
    else echo "SABOTAGE moved $1: red, NOT BY NAME"; echo "    ${out//$'\n'/$'\n    '}"; fail=1; fi; }
  mkmv
  if run check "$S/m" >/dev/null 2>&1; then echo "moved: the rendered relations: green"; else echo "moved: the rendered relations: FALSE RED"; fail=1; fi
  smv spec-version       packaging/m.spec '/^Conflicts: old-contract/ s/0\.21\.0/0.20.0/' 'states Conflicts: old-contract at a version other than 0.21.0'
  smv spec-gone          packaging/m.spec '/^Conflicts: oldlib/d'                        'no spec in packaging/ states Conflicts: oldlib < 1.4'
  smv spec-obsoletes     packaging/m.spec 's/^Conflicts: oldlib/Obsoletes: oldlib/'       'no spec in packaging/ states Conflicts: oldlib < 1.4'
  smv breaks-version     debian/control   '/^Breaks: old-contract/ s/0\.21\.0/0.22.0/'     'debian/control states Breaks: old-contract at a version other than 0.21.0'
  smv breaks-continued   debian/control   's/^ liboldlib0 \(<< 1\.4~\)/ liboldlib0 (<< 1.3~)/' 'debian/control states Breaks: liboldlib0 at a version other than 1.4'
  smv replaces-gone      debian/control   '/^Replaces: old-contract/d'                     'debian/control has no Replaces: old-contract (<< 0.21.0~)'
  smv breaks-gone        debian/control   '/^Breaks: old-contract/d'                       'debian/control has no Breaks: old-contract (<< 0.21.0~)'
  smv row-no-version     packaging/deps.txt 's/^(moved: +oldlib +liboldlib0) +1\.4/\1 next/' "deps-render: $DEPS: moved: 'oldlib' has no numeric version ('next')"
  smv row-no-deb-name    packaging/deps.txt 's/^moved: +oldlib +liboldlib0 +1\.4/moved:  oldlib  1.4/' "deps-render: $DEPS: moved: 'oldlib' has no numeric version"
  smv row-extra-field    packaging/deps.txt 's/^(moved: +oldlib +liboldlib0 +1\.4)/\1 OLD_REF/' "deps-render: $DEPS: moved: 'oldlib' takes <rpm name> <deb name> <version> and nothing else"
  # --write puts every moved version right from the row, and a second check is green
  mkmv; sed -i 's/0\.21\.0/0.19.0/' "$S/m/packaging/m.spec" "$S/m/debian/control"; sed -i 's/liboldlib0 (<< 1\.4~)/liboldlib0 (<< 1.2~)/' "$S/m/debian/control"
  run write "$S/m" >/dev/null 2>&1 || true
  if run check "$S/m" >/dev/null 2>&1; then echo "moved: WRITE repairs every relation: ok"; else echo "moved: WRITE left drift"; fail=1; fi
  # --moved prints the relations a row renders, for the packager to place in the receiving package's stanza
  mkmv
  if [ "$("$0" --moved "$S/m" 2>&1)" = "$(printf '%s\n' 'rpm: Conflicts: old-contract < 0.21.0' 'deb: Breaks: old-contract (<< 0.21.0~)' 'deb: Replaces: old-contract (<< 0.21.0~)' 'rpm: Conflicts: oldlib < 1.4' 'deb: Breaks: liboldlib0 (<< 1.4~)' 'deb: Replaces: liboldlib0 (<< 1.4~)')" ]
  then echo "moved: --moved prints the rendered relations"; else echo "moved: --moved printed something else"; "$0" --moved "$S/m" 2>&1 | sed 's/^/    /'; fail=1; fi
  # an OpenMixer package an install line names, undeclared by the packaging (installs.sh), through run check, with
  # deps.txt and without it
  installs_self_test || fail=1
  installs_self_test nodeps || fail=1
  [ "$fail" = 0 ] || exit 1
  echo "deps-render self-test: every drift red"
  exit 0
fi

mode=check
case "${1:-}" in
  --write) mode=write; shift ;;
  --check) shift ;;
  --floor) name="${2:?--floor needs a dependency name}"; root="${3:-.}"; load "$(cd "$root" && pwd)"
    for i in "${!RPM[@]}"; do [ "${RPM[$i]}" = "$name" ] && { echo "${FLOOR[$i]}"; exit 0; }; done
    echo "deps-render: $DEPS lists no $name" >&2; exit 1 ;;
  --moved) load "$(cd "${2:-.}" && pwd)"
    for i in "${!MVR[@]}"; do
      printf 'rpm: Conflicts: %s < %s\ndeb: Breaks: %s (<< %s~)\ndeb: Replaces: %s (<< %s~)\n' \
        "${MVR[$i]}" "${MVV[$i]}" "${MVD[$i]}" "${MVV[$i]}" "${MVD[$i]}" "${MVV[$i]}"
    done
    exit 0 ;;
esac
run "$mode" "$(cd "${1:-.}" && pwd)"
