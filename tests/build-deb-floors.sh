#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Generated lower-layer floors for debs (.github#312): floors-deb.py apply gives every bare Depends of an installed
# OpenMixer package (apt took it from openmixer.org, or a local file) "(>= <upstream version>)", the staged +git suffix
# dropped, and leaves a Debian package, an alternative, a substvar, a versioned name and the source stanza as they are;
# check fails a deb depending on an OpenMixer package with no version and passes a floored one. A runtime-only
# dependency the build root does not install gets the newest version an openmixer.org source serves, by dpkg's order
# (0.23.10 above 0.23.9; .github#399); one only Debian serves stays bare. The tools are fakes (dpkg is the real one
# when present). A Recommends is floored as a Depends is and brings "Breaks: <name> (<< <floor>)"; one built beside it gets that
# build's version; one in floors-bare.txt stays bare; one of ours nobody serves is refused by name; an older typed floor is
# raised, a version dpkg-shlibdeps found is not. With FLOORS_INSTALL=1 (a throwaway Debian container, as root: it installs
# packages) real packages prove the install. Sabotage: an apply that floors nothing turns the omx-contract arm red; a string max picks 0.23.9.
#
#   tests/build-deb-floors.sh
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
F=$here/.github/actions/build-deb/floors-deb.py
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; cat "$work/control" >&2 2>/dev/null || true; exit 1; }
mkdir "$work/s"; cp "$here/.github/actions/floors-bare.txt" "$work/"   # a sabotaged copy in s/ reads the list where the real one does
cat > "$work/dpkg-query" <<'X'
#!/bin/bash
case ${@: -1} in
  omx-contract) echo "install ok installed 0.23.2+git1795557437.5582f07" ;;
  libomx-domain0) echo "install ok installed 0.23.2" ;;
  boot-contract) echo "install ok installed 0.1.0" ;;
  python3) echo "install ok installed 3.13.5-1" ;;
  *) exit 1 ;;
esac
X
cat > "$work/apt-cache" <<'X'
#!/bin/bash
n=${@: -1}
case $n in
  omx-contract|libomx-domain0) src=" 500 https://www.openmixer.org/staging/deb trixie/main amd64 Packages" ;;
  python3) src=" 500 http://deb.debian.org/debian trixie/main amd64 Packages" ;;
  boot-contract) src="" ;;
esac
printf '%s:\n  Installed: x\n  Version table:\n *** x 100\n' "$n"
[ -n "$src" ] && printf '       %s\n' "$src"
printf '        100 /var/lib/dpkg/status\n     0.0.1 500\n        500 http://other.example/debian trixie/main amd64 Packages\n'
X
cat > "$work/dpkg-deb" <<'X'
#!/bin/bash
[ "$1" = -f ] || exit 0
case $3 in Package) echo demo ;; *) cat "$2.${3,,}" 2>/dev/null ;; esac
X
chmod +x "$work"/dpkg-query "$work"/apt-cache "$work"/dpkg-deb
export FLOORS_DPKG_QUERY=$work/dpkg-query FLOORS_APT_CACHE=$work/apt-cache FLOORS_DPKG_DEB=$work/dpkg-deb
cat > "$work/control" <<'X'
Source: demo
Build-Depends: debhelper-compat (= 13), omx-contract

Package: demo
Architecture: all
Depends: ${misc:Depends}, omx-contract, python3,
 libomx-domain0, boot-contract, omx-contract | other, omx-contract-data (= ${binary:Version})
Description: demo
 demo
X
cp "$work/control" "$work/control.orig"
python3 "$F" apply "$work/control" > "$work/out"
d=$(awk '/^Depends:/{f=1} f{printf "%s", $0} /^Description/{exit}' "$work/control")
case $d in *'omx-contract (>= 0.23.2),'*) ;; *) fail "omx-contract got no floor, or the staged +git suffix stayed: $d" ;; esac
case $d in *'libomx-domain0 (>= 0.23.2)'*) ;; *) fail "libomx-domain0 got no floor" ;; esac
case $d in *'boot-contract (>= 0.1.0)'*) ;; *) fail "a local-file sibling got no floor" ;; esac
# shellcheck disable=SC2016 # literal substvars, as debian/control spells them
for keep in '${misc:Depends}' ' python3,' 'omx-contract | other' 'omx-contract-data (= ${binary:Version})'; do
    case $d in *"$keep"*) ;; *) fail "changed what it must leave: $keep" ;; esac
done
grep -q '^Build-Depends: debhelper-compat (= 13), omx-contract$' "$work/control" || fail "the source stanza was touched"
grep -q 'floors: 3 generated' "$work/out" || fail "count line: $(cat "$work/out")"
echo "ok   apply: OpenMixer names floored at the upstream version; the rest and Build-Depends left"

echo 'omx-contract, python3' > "$work/bare.deb.depends"
echo 'omx-contract (>= 0.23.2), python3' > "$work/good.deb.depends"
if python3 "$F" check "$work/bare.deb" > "$work/out" 2>&1; then fail "check passed a deb depending on omx-contract bare"; fi
grep -q 'bare.deb Depends omx-contract with no version' "$work/out" || fail "check does not name it: $(cat "$work/out")"
python3 "$F" check "$work/good.deb" > "$work/out" 2>&1 || fail "check refused a floored deb: $(cat "$work/out")"
echo "ok   check: an unversioned OpenMixer dependency fails, a floored one passes"

# a runtime-only dependency: not installed, served by openmixer.org at 0.23.9 and 0.23.10, by Debian at 9.9
cat > "$work/apt-cache2" <<'X'
#!/bin/bash
n=${@: -1}
case $n in
  plugin-hostd-contract) printf '%s\n' "$n:" '  Installed: (none)' '  Candidate: 0.23.10-1' '  Version table:' \
      '     0.23.9-1 500' '        500 https://www.openmixer.org/deb trixie/main amd64 Packages' \
      '     0.23.10-1 500' '        500 https://www.openmixer.org/staging/deb trixie/main amd64 Packages' \
      '     9.9-1 100' '        100 http://deb.debian.org/debian trixie/main amd64 Packages' ;;
  only-debian) printf '%s\n' "$n:" '  Installed: (none)' '  Version table:' '     2.0-1 500' '        500 http://deb.debian.org/debian trixie/main amd64 Packages' ;;
esac
X
chmod +x "$work/apt-cache2"
# shellcheck disable=SC2016 # the fake's own text, expanded when it runs
command -v dpkg >/dev/null || { printf '#!/bin/bash\n# --compare-versions a gt b, for the fixtures: sort -V\n[ "$2" != "$4" ] && [ "$(printf "%%s\\n" "$2" "$4" | sort -V | tail -1)" = "$2" ]\n' > "$work/dpkg"; chmod +x "$work/dpkg"; export FLOORS_DPKG=$work/dpkg; }
printf '%s\n' 'Package: demo' 'Architecture: all' 'Depends: plugin-hostd-contract, only-debian' > "$work/control2"
FLOORS_APT_CACHE=$work/apt-cache2 python3 "$F" apply "$work/control2" > "$work/out"
grep -qx 'Depends: plugin-hostd-contract (>= 0.23.10),' "$work/control2" || fail "a runtime-only dependency got no floor at the newest served: $(cat "$work/control2")"
grep -qx ' only-debian' "$work/control2" || fail "a Debian-only dependency was floored: $(cat "$work/control2")"
echo 'plugin-hostd-contract' > "$work/served.deb.depends"
if FLOORS_APT_CACHE=$work/apt-cache2 python3 "$F" check "$work/served.deb" > "$work/out" 2>&1; then fail "check passed a deb depending on a served OpenMixer package bare"; fi
echo "ok   apply/check: a runtime-only dependency floored at the newest an openmixer.org source serves; a Debian-only one left"
# FreeREAC's channel beside ours: an installed package from freereac.github.io is one of ours, a served one is floored
cat > "$work/dpkg-query3" <<'X'
#!/bin/bash
case ${@: -1} in reac-pw) echo "install ok installed 1.0.46-1" ;; *) exit 1 ;; esac
X
cat > "$work/apt-cache3" <<'X'
#!/bin/bash
n=${@: -1}
case $n in
  reac-pw) printf '%s\n' "$n:" '  Installed: 1.0.46-1' '  Version table:' ' *** 1.0.46-1 500' '        500 https://freereac.github.io/deb trixie/main amd64 Packages' ;;
  reac-pw-dev) printf '%s\n' "$n:" '  Installed: (none)' '  Version table:' '     1.0.45-1 500' '        500 https://freereac.github.io/deb trixie/main amd64 Packages' '     1.0.47-1 500' '        500 https://freereac.github.io/deb trixie/main amd64 Packages' ;;
esac
X
chmod +x "$work/dpkg-query3" "$work/apt-cache3"
printf '%s\n' 'Package: demo' 'Architecture: all' 'Depends: reac-pw, reac-pw-dev' > "$work/control3"
FLOORS_DPKG_QUERY=$work/dpkg-query3 FLOORS_APT_CACHE=$work/apt-cache3 python3 "$F" apply "$work/control3" > "$work/out"
grep -q 'reac-pw (>= 1.0.46)' "$work/control3" || fail "an installed package of freereac.github.io got no floor: $(cat "$work/control3")"
grep -q 'reac-pw-dev (>= 1.0.47)' "$work/control3" || fail "a package freereac.github.io serves got no floor at the newest: $(cat "$work/control3")"
echo "ok   apply: a package of FreeREAC's channel is floored as ours are"
sed 's/^    best = None$/    return max(versions) if versions else None/' "$F" > "$work/s/sab-max.py"
! cmp -s "$F" "$work/s/sab-max.py" || fail "the string-max sabotage did not apply"
printf '%s\n' 'Package: demo' 'Architecture: all' 'Depends: plugin-hostd-contract' > "$work/control3"
FLOORS_APT_CACHE=$work/apt-cache2 python3 "$work/s/sab-max.py" apply "$work/control3" > /dev/null
grep -q 'plugin-hostd-contract (>= 0.23.9)' "$work/control3" || fail "the string-max sabotage did not take: $(cat "$work/control3")"
echo "ok   sabotage: a string max floors at 0.23.9, the runtime-only arm goes red"

# weak dependencies: floored like the others, with the Breaks that makes apt honour the floor
cat > "$work/apt-cache3" <<'X'
#!/bin/bash
case ${@: -1} in
  plugin-hostd) printf '%s\n' 'plugin-hostd:' '  Installed: (none)' '  Version table:' \
      '     0.26.1-1 500' '        500 https://www.openmixer.org/deb trixie/main amd64 Packages' \
      '     0.27.1-1 500' '        500 https://www.openmixer.org/staging/deb trixie/main amd64 Packages' ;;
esac
X
chmod +x "$work/apt-cache3"
weak() { printf '%s\n' 'Package: demo' "$@" 'Description: demo' > "$work/control4"; FLOORS_APT_CACHE=$work/apt-cache3 python3 "${P:-$F}" apply "$work/control4" > "$work/out" 2>&1; }
flat() { sed -e ':a' -e 'N;$!ba' -e 's/,\n /, /g' "$work/control4" | grep "^$1:" || true; }
weak 'Depends: plugin-hostd (>= 0.20)' 'Breaks: other (<< 2)' 'Recommends: plugin-hostd, linuxptp, openmixer-manual, a | b' || fail "apply refused the weak dependencies: $(cat "$work/out")"
[ "$(flat Recommends)" = 'Recommends: plugin-hostd (>= 0.27.1), linuxptp, openmixer-manual, a | b' ] || fail "Recommends is: $(flat Recommends)"
[ "$(flat Breaks)" = 'Breaks: other (<< 2), plugin-hostd (<< 0.27.1)' ] || fail "Breaks is: $(flat Breaks)"
[ "$(flat Depends)" = 'Depends: plugin-hostd (>= 0.20)' ] || fail "a Depends no debian/control types was raised: $(flat Depends)"
weak 'Recommends: plugin-hostd (>= 0.26.0~)' || fail "apply refused a typed floor: $(cat "$work/out")"
[ "$(flat Recommends)$(flat Breaks)" = 'Recommends: plugin-hostd (>= 0.27.1)Breaks: plugin-hostd (<< 0.27.1)' ] || fail "an older typed floor was kept: $(cat "$work/control4")"
grep -q 'typed as 0.26.0~, older than the set this is built against: raised' "$work/out" || fail "a raised floor is not said"
if weak 'Recommends: omx-clap-host'; then fail "apply passed a package of ours nobody serves"; fi
grep -q 'Recommends omx-clap-host: no openmixer.org or freereac.github.io source of this build serves it' "$work/out" || fail "the refusal does not name it: $(cat "$work/out")"
echo "ok   apply: a Recommends of ours has its floor and its Breaks, an older typed floor is raised, an unresolved one refused by name"
# a packed set (devel-deps): a local source pinned at 1001, as apt 3.0 prints it, its priority one column to the left
setdir=$(sed -n 's/^d=${DEPS_DIR:-\(.*\)}$/\1/p' "$here/.github/actions/devel-deps/deps-set.sh")
[ -n "$setdir" ] || fail "deps-set.sh names no directory for the set"
sed "s#^esac#  omx-clap-host) printf '%s\\\\n' 'omx-clap-host:' '  Installed: (none)' '  Version table:' '     0.45.2 1001' '       1001 file:$setdir ./ Packages' ;;\n&#" "$work/apt-cache3" > "$work/apt-cache4"
chmod +x "$work/apt-cache4"; sed -i "s/apt-cache3/apt-cache4/" "$work/apt-cache4"
inset() { printf '%s\n' 'Package: demo' 'Recommends: omx-clap-host' 'Description: demo' > "$work/control4"; FLOORS_APT_CACHE=$work/apt-cache4 python3 "$1" apply "$work/control4" > "$work/out" 2>&1; }
inset "$F" || fail "a package only the packed set serves was refused: $(cat "$work/out")"
[ "$(flat Recommends)" = 'Recommends: omx-clap-host (>= 0.45.2)' ] || fail "the set's version is not the floor: $(flat Recommends)"
sed 's/ {6,10}-/ {8}-/' "$F" > "$work/s/sab-width.py"
! cmp -s "$F" "$work/s/sab-width.py" || fail "the width sabotage did not apply"
if inset "$work/s/sab-width.py"; then fail "sabotage: a source line read at eight columns only still passed"; fi
echo "ok   apply: a Recommends only the packed set serves (pin 1001) has the set's version; read at eight columns it is refused"
wdeb() { printf '%s\n' "$2" > "$work/$1.deb.recommends"; printf '%s\n' "$3" > "$work/$1.deb.breaks"; }
wdeb wbare plugin-hostd ''; wdeb wnobreak 'plugin-hostd (>= 0.27.1)' 'plugin-hostd (<< 0.26.1)'
wdeb wgood 'plugin-hostd (>= 0.27.1), openmixer-manual, linuxptp' 'plugin-hostd (<< 0.27.1)'
chk() { FLOORS_APT_CACHE=$work/apt-cache3 python3 "$F" check "$work/$1.deb" > "$work/out" 2>&1; }
if chk wbare; then fail "check passed a bare Recommends of ours"; fi
grep -q 'wbare.deb Recommends plugin-hostd with no version' "$work/out" || fail "check does not name the bare Recommends"
if chk wnobreak; then fail "check passed a floored Recommends with no Breaks at the floor"; fi
grep -q 'wnobreak.deb recommends plugin-hostd (>= 0.27.1) and does not break' "$work/out" || fail "check does not name the missing Breaks"
chk wgood || fail "check refused a good one: $(cat "$work/out")"
echo "ok   check: a Recommends of ours that is bare, or has no Breaks at its floor, fails"
sed 's/^        if breaks:$/        if False:/' "$F" > "$work/s/sab-breaks.py"
! cmp -s "$F" "$work/s/sab-breaks.py" || fail "the Breaks sabotage did not apply"
P=$work/s/sab-breaks.py weak 'Recommends: plugin-hostd'
[ -z "$(flat Breaks)" ] || fail "the Breaks sabotage did not take"
echo "ok   sabotage: without the Breaks the weak arm goes red"

# REAC-MARK: FreeREAC's channel is a second one a build has to add. Without it nobody serves these names, and each is refused in
# Recommends and in Depends; a stranger's name that only looks alike is left as it is
reac() { # <floors-deb.py>: every FreeREAC name is refused by name in the field REAC_FIELD
    local r
    for r in reac-pw reac-stageboxes libreac1 libreac-transport1 freereac-release; do
        if P=$1 weak "$REAC_FIELD: $r"; then return 1; fi
        grep -q "$REAC_FIELD $r: no openmixer.org or freereac.github.io source of this build serves it" "$work/out" || return 1
    done
}
alike() { P=$1 weak 'Depends: libreactor1' 'Recommends: libreactor1, reactphysics3d, freereaction' &&
    [ "$(flat Depends)$(flat Recommends)" = 'Depends: libreactor1Recommends: libreactor1, reactphysics3d, freereaction' ]; }
REAC_FIELD=Recommends; reac "$F" || fail "a FreeREAC package nobody serves passed as a Recommends: $(cat "$work/out")"
REAC_FIELD=Depends; reac "$F" || fail "a FreeREAC package nobody serves passed as a Depends: $(cat "$work/out")"
alike "$F" || fail "a name that only looks like FreeREAC's is not left alone: $(cat "$work/out" "$work/control4")"
printf '%s\n' 'reac-pw 1.2.3' > "$work/REAC-SET"
FLOORS_RELEASE_SET=$work/REAC-SET weak 'Depends: reac-pw' || fail "a FreeREAC package of the release set was refused: $(cat "$work/out")"
[ "$(flat Depends)" = 'Depends: reac-pw (>= 1.2.3)' ] || fail "the release set's version is not the floor: $(flat Depends)"
echo "ok   apply: a FreeREAC name nobody serves is refused by name in Depends and Recommends; the release set's version is its floor"
# built beside this package, it needs no source: a Depends on it is left as written
owned() { # <floors-deb.py>
    FLOORS_APT_CACHE=$work/apt-cache3 python3 - "$1" > "$work/out" 2>&1 <<'PY'
import importlib.util, sys
spec = importlib.util.spec_from_file_location('floors_deb', sys.argv[1])
m = importlib.util.module_from_spec(spec)
spec.loader.exec_module(m)
value, n, breaks = m.floor_field('reac-stageboxes', own={'reac-stageboxes': '1.4.0'})
sys.exit((value, n, breaks) != ('reac-stageboxes', 0, []))
PY
}
owned "$F" || fail "a FreeREAC package built beside this one is not left alone: $(cat "$work/out")"
echo "ok   apply: a FreeREAC package built beside this one needs no source"
broken() { sed "$2" "$F" > "$work/s/sab-reac.py"; ! cmp -s "$F" "$work/s/sab-reac.py" || fail "the sabotage ($1) did not apply"; }
broken 'the names not known' 's/if (HOUSE.match(d) or REAC.match(d))/if HOUSE.match(d)/'
REAC_FIELD=Recommends; if reac "$work/s/sab-reac.py"; then fail "sabotage: without the names a Recommends is still refused"; fi
broken 'Depends not looked at' 's/(weak or REAC.match(d) and d not in own)/weak/'
REAC_FIELD=Depends; if reac "$work/s/sab-reac.py"; then fail "sabotage: without the Depends arm it is still refused"; fi
broken 'the packages built beside it not looked at' 's/(weak or REAC.match(d) and d not in own)/(weak or REAC.match(d))/'
if owned "$work/s/sab-reac.py"; then fail "sabotage: without the exemption a package built beside this one still passes"; fi
grep -q 'Unresolved: Depends reac-stageboxes: no openmixer.org' "$work/out" || fail "sabotage: the refusal is not of the package built beside: $(cat "$work/out")"
broken 'a loose pattern' 's/^REAC = .*/REAC = re.compile("(lib|free)?reac")/'
if alike "$work/s/sab-reac.py"; then fail "sabotage: a loose pattern left a stranger's name alone"; fi
echo "ok   sabotage: without the names, or without the Depends arm, a FreeREAC package passes bare; without the exemption one built beside is refused; a loose pattern refuses a stranger's"

# RELEASE-SET-MARK: a package of the same release set that no source serves for this architecture yet has the list's version;
# an installed one, and one any source serves, never takes it from the list
cat > "$work/apt-cache5" <<'X'
#!/bin/bash
case ${@: -1} in
  omx-contract) printf '%s\n' "omx-contract:" '  Installed: 0.23.2' '  Version table:' ' *** 0.23.2 500' '        500 https://www.openmixer.org/deb trixie/main amd64 Packages' '        100 /var/lib/dpkg/status' ;;
  only-debian) printf '%s\n' 'only-debian:' '  Installed: (none)' '  Version table:' '     2.0-1 500' '        500 http://deb.debian.org/debian trixie/main amd64 Packages' ;;
  *) exec "$(dirname "$0")/apt-cache3" "$@" ;;
esac
X
chmod +x "$work/apt-cache5"
printf '%s\n' '# the set' 'omx-clap-host 0.45.2' 'plugin-hostd 0.30.0' 'omx-contract 9.9.9' 'only-debian 9.9.9' 'libplugin-qualification-db0 0.4.1' > "$work/RELEASE-SET"
listed() { # <floors-deb.py>
    printf '%s\n' 'Package: demo' 'Depends: libplugin-qualification-db0' 'Recommends: omx-clap-host, plugin-hostd, omx-contract, only-debian' 'Description: demo' > "$work/control4"
    cp "$work/control4" "$work/control4.orig"
    FLOORS_RELEASE_SET=$work/RELEASE-SET FLOORS_APT_CACHE=$work/apt-cache5 python3 "$1" apply "$work/control4" > "$work/out" 2>&1
}
asked() {
    [ "$(flat Depends)" = 'Depends: libplugin-qualification-db0 (>= 0.4.1)' ] &&
        [ "$(flat Recommends)" = 'Recommends: omx-clap-host (>= 0.45.2), plugin-hostd (>= 0.27.1), omx-contract (>= 0.23.2), only-debian' ] &&
        [ "$(flat Breaks)" = 'Breaks: omx-clap-host (<< 0.45.2), plugin-hostd (<< 0.27.1), omx-contract (<< 0.23.2)' ]
}
listed "$F" || fail "a package of the release set was refused: $(cat "$work/out")"
asked || fail "the floors of the release set are not as they must be: $(cat "$work/control4")"
grep -qxF 'floor: omx-clap-host (>= 0.45.2) (from the release set: not served for this architecture yet)' "$work/out" || fail "the log does not say the floor came from the release set: $(cat "$work/out")"
! grep -q 'plugin-hostd (>= .*from the release set' "$work/out" || fail "a served one is said to come from the release set"
wdeb lbare omx-clap-host ''; wdeb lgood 'omx-clap-host (>= 0.45.2)' 'omx-clap-host (<< 0.45.2)'
lchk() { FLOORS_RELEASE_SET=$work/RELEASE-SET chk "$1"; }
if lchk lbare; then fail "check passed a bare Recommends of a package of the release set"; fi
grep -q 'lbare.deb Recommends omx-clap-host with no version' "$work/out" || fail "check does not name it: $(cat "$work/out")"
lchk lgood || fail "check refused a floor of the release set: $(cat "$work/out")"
unread() { # <what> <words>
    if listed "$F"; then fail "apply passed $1"; fi
    grep -qF "$2" "$work/out" || fail "$1 is not named: $(cat "$work/out")"
    cmp -s "$work/control4" "$work/control4.orig" || fail "$1: the control file was changed"
}
cp "$work/RELEASE-SET" "$work/set.list"
echo 'plugin-hostd-protocol >= 0.30.0' >> "$work/RELEASE-SET"; unread 'a line that is no version' 'not "<package> <version>" in the release set: plugin-hostd-protocol >= 0.30.0'
{ cat "$work/set.list"; echo 'omx-clap-host 0.45.3'; } > "$work/RELEASE-SET"; unread 'a package listed twice' 'the release set lists omx-clap-host twice'
grep -v omx-clap-host "$work/set.list" > "$work/RELEASE-SET"; unread 'a package in neither place' 'Recommends omx-clap-host: no openmixer.org or freereac.github.io source of this build serves it and the release set does not list it'
rm "$work/RELEASE-SET"; unread 'a named list that is not there' "the release set $work/RELEASE-SET (FLOORS_RELEASE_SET) is not there"
cp "$work/set.list" "$work/RELEASE-SET"
grep -qF "os.environ.get('FLOORS_RELEASE_SET') or '$setdir/RELEASE-SET'" "$F" || fail "floors-deb.py does not read the RELEASE-SET that deps-set.sh keeps in $setdir"
echo "ok   release set: read last, for what nobody serves; its floor has its Breaks and is said; an unread line, a double, a missing file are refused"
sab() { # <name> <sed>
    sed "$2" "$F" > "$work/s/sab-set.py"; ! cmp -s "$F" "$work/s/sab-set.py" || fail "the $1 sabotage did not apply"
    ! { listed "$work/s/sab-set.py" && asked; } || fail "the $1 sabotage did not take"
}
sab 'list never read' 's/^        if not got and name in LISTED .*$/        if False:/'
sab 'list before the served one' 's/^        if not got and name in LISTED .*$/        if name in LISTED:/'
sab "another source's own taken from the list" 's/ and not served_by_others(name):$/:/'
echo "ok   sabotage: a list never read, read before the sources, or read for a package another one serves turns the arm red"

# the install, with real packages and the real apt: an old plugin-hostd beside a new console that apply-deb floored
if [ "${FLOORS_INSTALL:-}" = 1 ]; then
    mk() { # <package> <version> <folder> [control line]
        rm -rf "$work/p"; mkdir -p "$work/p/DEBIAN" "$3"
        printf '%s\n' "Package: $1" "Version: $2" 'Architecture: all' 'Maintainer: t <t@t>' ${4:+"$4"} 'Description: x' > "$work/p/DEBIAN/control"
        dpkg-deb --root-owner-group -b "$work/p" "$3/$1_$2_all.deb" >/dev/null
    }
    I=$work/inst; chmod 755 "$work"; mkdir -p "$work/lists/partial"
    mk plugin-hostd 0.26.1 "$I/old"; mk console 0.1 "$I/old" 'Recommends: plugin-hostd'; mk plugin-hostd 0.27.1 "$I/new"
    # two built in one tree: the types of debian/control are compared, and the one built beside it gives its own version
    mkdir -p "$work/tree/debian"; printf 'Package: console\nDepends: libold (>= 1), plugin-hostd (>= 0.20)\n' > "$work/tree/debian/control"
    mk console 0.2 "$I/only" 'Recommends: plugin-hostd'
    mk typed 1 "$work/t" 'Depends: plugin-hostd (>= 0.20)'; mk beside 1 "$work/t" 'Recommends: typed-extra'; mk typed-extra 0.2~git7 "$work/t"
    (cd "$work/tree" && env -u FLOORS_DPKG_DEB FLOORS_APT_CACHE="$work/apt-cache3" python3 "$F" apply-deb "$I/only/"*.deb "$work/t/"*.deb) > "$work/out" || fail "apply-deb: $(cat "$work/out")"
    [ "$(dpkg-deb -f "$I/only/console_0.2_all.deb" Recommends)" = 'plugin-hostd (>= 0.27.1)' ] || fail "built Recommends: $(dpkg-deb -f "$I/only/console_0.2_all.deb" Recommends)"
    [ "$(dpkg-deb -f "$work/t/beside_1_all.deb" Recommends)" = 'typed-extra (>= 0.2~git7)' ] || fail "one built beside it: $(dpkg-deb -f "$work/t/beside_1_all.deb" Recommends)"
    [ "$(dpkg-deb -f "$work/t/typed_1_all.deb" Depends)" = 'plugin-hostd (>= 0.27.1)' ] || fail "a typed older Depends was kept"
    cp "$I/only/"*.deb "$I/new/"
    for r in old new only; do (cd "$I/$r" && dpkg-scanpackages -m . > Packages 2>/dev/null); done
    d() { # <repos> <apt-get words>
        local r src=$1; shift
        for r in $src; do echo "deb [trusted=yes] file:$I/$r ./"; done > "$work/sources.list"
        for r in update "$*"; do
            # shellcheck disable=SC2086 # the words of one command
            DEBIAN_FRONTEND=noninteractive apt-get -y -o Dir::Etc::sourcelist="$work/sources.list" -o Dir::Etc::sourceparts=- -o Dir::State::lists="$work/lists" -o APT::Sandbox::User=root $r > "$work/apt.log" 2>&1 || return
        done
    }
    has() { dpkg-query -W -f '${db:Status-Abbrev}${Package}-${Version}\n' console plugin-hostd 2>/dev/null | sed -n 's/^ii *//p' | sort | paste -sd' '; }
    start() { dpkg -P console plugin-hostd >/dev/null 2>&1 || true; d old install console plugin-hostd || { cat "$work/apt.log" >&2; fail "cannot install the old pair"; }; }
    for c in upgrade 'install console'; do
        start; d 'old new' "$c" || { cat "$work/apt.log" >&2; fail "apt-get $c failed with the new package there"; }
        [ "$(has)" = 'console-0.2 plugin-hostd-0.27.1' ] || fail "apt-get $c did not move the old package up: $(has)"
    done
    for c in upgrade full-upgrade '--no-remove install console'; do
        start; d 'old only' "$c" || true
        [ "$(has)" = 'console-0.1 plugin-hostd-0.26.1' ] || fail "apt-get $c without the new package changed something: $(has)"
    done
    # installed by name, apt's answer to a Breaks is its own: it takes the old package out, and says so before it does
    start; d 'old only' install console || true
    if [ "$(has)" != console-0.2 ] || ! grep -q 'will be REMOVED' "$work/apt.log"; then fail "apt-get install console without the new package left $(has)"; fi
    dpkg -P console >/dev/null 2>&1; d only install console || { cat "$work/apt.log" >&2; fail "a fresh install without the recommended package failed"; }
    [ "$(has)" = console-0.2 ] || fail "the fresh install holds $(has)"
    dpkg -P console >/dev/null 2>&1
    echo "ok   install: the old package is moved up with the new one there; without it an upgrade holds the console back; a fresh install works"
else echo "skip install arm: FLOORS_INSTALL is not 1 (CI's Debian container sets it)"; fi

# apply-deb on a real package (needs dpkg-deb): the BUILT control gets the floors on one line, the package still
# unpacks, and two repacks with one SOURCE_DATE_EPOCH are the same bytes
if command -v dpkg-deb >/dev/null; then
    real_deb=$(command -v dpkg-deb)
    mkdir -p "$work/pkg/DEBIAN" "$work/pkg/usr/share/demo"; echo x > "$work/pkg/usr/share/demo/x"
    printf '%s\n' 'Package: demo' 'Version: 1.0' 'Architecture: all' 'Maintainer: t <t@t>' \
        'Depends: omx-contract, python3' 'Description: demo' ' demo' > "$work/pkg/DEBIAN/control"
    FLOORS_DPKG_DEB=$real_deb dpkg-deb --root-owner-group -b "$work/pkg" "$work/demo.deb" >/dev/null
    cp "$work/demo.deb" "$work/demo2.deb"
    SOURCE_DATE_EPOCH=1795600000 FLOORS_DPKG_DEB=$real_deb python3 "$F" apply-deb "$work/demo.deb" > "$work/out"
    SOURCE_DATE_EPOCH=1795600000 FLOORS_DPKG_DEB=$real_deb python3 "$F" apply-deb "$work/demo2.deb" > /dev/null
    [ "$(dpkg-deb -f "$work/demo.deb" Depends)" = 'omx-contract (>= 0.23.2), python3' ] || fail "apply-deb: built Depends is $(dpkg-deb -f "$work/demo.deb" Depends)"
    cmp -s "$work/demo.deb" "$work/demo2.deb" || fail "apply-deb: two repacks with one SOURCE_DATE_EPOCH differ"
    FLOORS_DPKG_DEB=$real_deb python3 "$F" check "$work/demo.deb" > "$work/out" 2>&1 || fail "check refused the floored deb: $(cat "$work/out")"
    echo "ok   apply-deb: the built package carries the floor, the same bytes twice, and passes check"

    # restamp: a .changes and a .buildinfo written for the package BEFORE its repack name its old sums; after restamp
    # every size and sum they list is the file's own. A package with nothing to floor is not repacked at all.
    rm -rf "$work/pkg2"; cp -r "$work/pkg" "$work/pkg2"; sed -i 's/^Depends: .*/Depends: python3/' "$work/pkg2/DEBIAN/control"
    mkdir -p "$work/out2"; dpkg-deb --root-owner-group -b "$work/pkg" "$work/out2/demo_1.0_all.deb" >/dev/null
    dpkg-deb --root-owner-group -b "$work/pkg2" "$work/out2/plain_1.0_all.deb" >/dev/null
    python3 - "$work/out2" <<'X'
import hashlib, os, sys
d = sys.argv[1]
def line(algo, f):
    b = open(os.path.join(d, f), 'rb').read(); return f' {hashlib.new(algo, b).hexdigest()} {len(b)} {f}'
debs = ['demo_1.0_all.deb', 'plain_1.0_all.deb']
open(f'{d}/demo_1.0_all.buildinfo', 'w').write('Format: 1.0\nSource: demo\nChecksums-Sha256:\n' + '\n'.join(line('sha256', f) for f in debs) + '\n')
files = debs + ['demo_1.0_all.buildinfo']
ch = 'Format: 1.8\nSource: demo\nChecksums-Sha1:\n' + '\n'.join(line('sha1', f) for f in files) + '\nChecksums-Sha256:\n' + '\n'.join(line('sha256', f) for f in files)
ch += '\nFiles:\n' + '\n'.join(line('md5', f).replace(f' {f}', f' misc optional {f}') for f in files) + '\n'
open(f'{d}/demo_1.0_all.changes', 'w').write(ch)
X
    plain_before=$(sha256sum < "$work/out2/plain_1.0_all.deb")
    SOURCE_DATE_EPOCH=1795600000 FLOORS_DPKG_DEB=$real_deb python3 "$F" apply-deb "$work/out2/demo_1.0_all.deb" "$work/out2/plain_1.0_all.deb" > "$work/out"
    [ "$(sha256sum < "$work/out2/plain_1.0_all.deb")" = "$plain_before" ] || fail "apply-deb repacked a package with nothing to floor"
    python3 "$F" restamp "$work/out2/demo_1.0_all.changes" > "$work/out" || fail "restamp failed: $(cat "$work/out")"
    python3 - "$work/out2" <<'X' || fail "restamp left a sum that is not the file's"
import hashlib, os, re, sys
d = sys.argv[1]; algos = {'Files': 'md5', 'Checksums-Sha1': 'sha1', 'Checksums-Sha256': 'sha256'}
for name in ('demo_1.0_all.changes', 'demo_1.0_all.buildinfo'):
    field = None
    for l in open(os.path.join(d, name)).read().split('\n'):
        m = re.match(r'^([A-Za-z0-9-]+):', l)
        if m: field = m.group(1); continue
        if field in algos and l.startswith(' ') and l.strip():
            p = l.split(); b = open(os.path.join(d, p[-1]), 'rb').read()
            assert p[0] == hashlib.new(algos[field], b).hexdigest() and p[1] == str(len(b)), (name, l)
X
    echo "ok   restamp: every sum the .changes and the .buildinfo list is the repacked file's; a package with no floor is not repacked"

    # a build of the second architecture finds the first one's .changes in the same parent directory (omx2, 2026-12-13:
    # plugin-hostd-protocol v0.22.7 and v0.23.0 lost every deb): the build's own step must hand EVERY .changes to restamp
    # and to lintian as separate arguments, never one newline-joined string. The block is build-deb.sh's own lines.
    B=$here/.github/actions/build-deb/build-deb.sh
    blk() { sed -n '/^# CHANGES-BEGIN$/,/^# CHANGES-END$/p' "$1"; }
    [ -n "$(blk "$B")" ] || fail "build-deb.sh has no CHANGES-BEGIN..CHANGES-END block"
    two=$work/two; mkdir -p "$two/b" "$two/bin"; cd "$two/b"
    for a in amd64 arm64; do
        cp "$work/out2/demo_1.0_all.changes" "$two/demo_1.0_$a.changes"
    done
    printf '#!/bin/sh\nprintf "%%s\\n" "$@" > "%s/lintian.args"\n' "$two" > "$two/bin/lintian"; chmod +x "$two/bin/lintian"
    run_block() { ( cd "$two/b"; here=$here/.github/actions/build-deb name=demo lint=1 tag=x real= PATH="$two/bin:$PATH" bash -euo pipefail -c "suppress=(); $(blk "$1")" ); }
    run_block "$B" > "$work/out" 2>&1 || fail "the changes block failed on two .changes: $(cat "$work/out")"
    [ "$(grep -c 'restamped demo_1.0_.*changes' "$work/out")" = 2 ] || fail "restamp did not name both .changes: $(cat "$work/out")"
    [ "$(wc -l < "$two/lintian.args")" -ge 2 ] && grep -q 'amd64.changes' "$two/lintian.args" && grep -q 'arm64.changes' "$two/lintian.args" \
        || fail "lintian was not given both .changes as arguments: $(cat "$two/lintian.args")"
    cd "$work"
    sed -e 's/^mapfile -t changes < <(ls .*$/changes=$(ls ..\/"${name}"_*.changes)/' -e 's/"${changes\[@\]}"/"$changes"/g' "$B" > "$work/sab-changes.sh"
    ! cmp -s "$B" "$work/sab-changes.sh" || fail "the one-string sabotage did not apply"
    ! run_block "$work/sab-changes.sh" > "$work/out" 2>&1 || fail "sabotage: the one-string form passed two .changes (the arm above would be decoration)"
    echo "ok   build-deb: both architectures' .changes are restamped and linted as separate arguments; the one-string form goes red"
else
    echo "skip apply-deb arm: no dpkg-deb here (CI runs it)"
fi

# end to end (needs dpkg-buildpackage, debhelper and lintian): a real package whose Depends names an OpenMixer package
# goes through build-deb.sh with lintian on; the floor lands in the built .deb and lintian passes on the restamped
# .changes (it failed with checksum-mismatch-in-changes-file before restamp, .github#312)
if command -v dpkg-buildpackage >/dev/null && command -v lintian >/dev/null && command -v dh >/dev/null; then
    src=$work/e2e/demo; mkdir -p "$src/debian/source"; git -C "$work/e2e" init -q demo 2>/dev/null || git init -q "$src"
    echo '3.0 (native)' > "$src/debian/source/format"
    printf 'demo (1.0.0) unstable; urgency=medium\n\n  * Initial release.\n\n -- Tools Test <tools-test@example.invalid>  Thu, 26 Nov 2026 00:00:00 +0000\n' > "$src/debian/changelog"
    printf '%s\n' 'Source: demo' 'Section: misc' 'Priority: optional' 'Maintainer: Tools Test <tools-test@example.invalid>' \
        'Build-Depends: debhelper-compat (= 13)' 'Standards-Version: 4.7.0' 'Rules-Requires-Root: no' '' 'Package: demo' \
        'Architecture: all' 'Depends: ${misc:Depends}, omx-contract' 'Description: fixture of the generated floors test' \
        ' A fixture whose dependency on an OpenMixer package gets its floor.' > "$src/debian/control"
    mkdir -p "$src/data"; echo fixture > "$src/data/fixture.txt"; echo 'data/fixture.txt usr/share/demo' > "$src/debian/demo.install"
    printf '#!/usr/bin/make -f\n%%:\n\tdh $@\n' > "$src/debian/rules"; chmod +x "$src/debian/rules"
    printf 'Format: https://www.debian.org/doc/packaging-manuals/copyright-format/1.0/\n\nFiles: *\nCopyright: 2026 Tools Test\nLicense: GPL-3+\n On Debian systems, see /usr/share/common-licenses/GPL-3.\n' > "$src/debian/copyright"
    git -C "$src" -c user.name=t -c user.email=t@t add -A; git -C "$src" -c user.name=t -c user.email=t@t -c commit.gpgsign=false commit -qm demo
    mkdir -p "$work/e2e/out"
    if (cd "$src" && env -u FLOORS_DPKG_DEB FLOORS_DPKG_QUERY=$work/dpkg-query FLOORS_APT_CACHE=$work/apt-cache \
            bash "$here/.github/actions/build-deb/build-deb.sh" -r "$work/e2e/out") > "$work/e2e.log" 2>&1; then
        d=$(dpkg-deb -f "$work/e2e/out/demo_1.0.0_all.deb" Depends)
        case $d in *'omx-contract (>= 0.23.2)'*) ;; *) fail "e2e: the built Depends is $d" ;; esac
        ! grep -q -E 'checksum-mismatch-in-changes-file|file-size-mismatch' "$work/e2e.log" || fail "e2e: lintian found stale sums"
        echo "ok   e2e: build-deb.sh floors the built package and lintian passes on its restamped .changes"
    else
        tail -25 "$work/e2e.log" >&2; fail "e2e: build-deb.sh failed (lintian on the restamped .changes?)"
    fi
else
    echo "skip e2e arm: no dpkg-buildpackage/debhelper/lintian here (CI's deb job runs it)"
fi

sed "s/out.append(f'{d} (>= {v})')/out.append(d)/" "$F" > "$work/s/sab.py"
cp "$work/control.orig" "$work/control"; python3 "$work/s/sab.py" apply "$work/control" >/dev/null
! grep -q 'omx-contract (>= 0.23.2)' "$work/control" || fail "the sabotage did not take"
echo "ok   sabotage: without the floor the apply arm goes red"
echo "build-deb-floors.sh: all arms ok"
