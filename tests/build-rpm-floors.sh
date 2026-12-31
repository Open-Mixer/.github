#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Generated lower-layer floors (.github#312, #399): floors.sh apply gives every bare Requires of an installed OpenMixer
# package (from an openmixer* repository or a local file) ">= <installed version>", a bare Requires the build root does
# not install but an openmixer* repository serves ">= <the newest served>" (by version order: 0.23.10 above 0.23.9),
# and every bare BuildRequires of an installed OpenMixer package its installed version; it leaves a third-party package
# (installed from Fedora, even one our channel also serves), a versioned name, a macro, a capability, a rich dependency
# and a name nobody of ours serves as they are. floors.sh check fails a built package requiring an OpenMixer package,
# installed or served, with no version and passes one with its floor. A name with the architecture on it (<name>%{?_isa},
# built <name>(x86-64)) is that package: floored with the macro kept, refused when it is bare. rpm and dnf are fakes.
# A Recommends is floored as a Requires is, and brings "Conflicts: <name> < <floor>"; one the spec makes itself gets this build's
# version; one in floors-bare.txt stays bare; one of ours nobody serves is refused by name; an older typed floor is raised. Where
# rpmbuild and dnf are there, real packages prove the install: the old one moves up, is refused when the new one is not there,
# and a fresh install without it works.
# Sabotage: apply that writes no floor turns the omx-contract arm red; a served() that answers nothing turns the
# runtime-only arm red; a string sort in place of sort -V picks 0.23.9; a floors.sh that takes <name>%{?_isa} for no package
# leaves it bare and passes the built one.
#
#   tests/build-rpm-floors.sh
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
F=$here/.github/actions/build-rpm/floors.sh
work=$(mktemp -d); trap 'rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; cat "$work/spec" >&2 2>/dev/null || true; exit 1; }
cat > "$work/rpm" <<'X'
#!/bin/bash
# installed: omx-contract 0.23.2 and omx-dsp-wasm 0.34.2 (openmixer), boot-contract 0.1.0 (@commandline), python3 3.14 (fedora)
if [ "$1" = -qp ]; then
  case $2 in --requires|--recommends|--conflicts) cat "$3.${2#--}" 2>/dev/null ;; --qf) echo "demo 1.0" ;; esac; exit 0
fi
case ${@: -1} in
  omx-contract) echo 0.23.2 ;; omx-dsp-wasm) echo 0.34.2 ;; boot-contract) echo 0.1.0 ;; python3) echo 3.14.0 ;;
  clap-devel) echo 1.2.9 ;; reac-pw) echo 1.0.46 ;;
  *) echo "package ${@: -1} is not installed"; exit 1 ;;
esac
X
cat > "$work/dnf" <<'X'
#!/bin/bash
# --installed: the repository an installed package came from; --available: every repository's offer, "<repoid> <version>"
case " $* " in
  *" --available "*)
    case ${@: -1} in
      plugin-hostd-contract) printf '%s\n' 'openmixer-noarch 0.22.0' 'openmixer-staging-noarch 0.23.9' 'openmixer-staging-noarch 0.23.10' 'fedora 9.9.9' ;;
      clap-devel) printf '%s\n' 'openmixer 1.2.10' 'fedora 1.2.9' ;;
      only-fedora) echo 'fedora 2.0' ;;
      reac-pw-data) printf '%s\n' 'freereac 1.0.46' 'freereac 1.0.47' ;;
      plugin-hostd) printf '%s\n' 'openmixer 0.26.1' 'openmixer-staging 0.27.1' ;;
    esac ;;
  *) case ${@: -1} in omx-contract|omx-dsp-wasm) echo openmixer-testing-noarch ;; boot-contract) echo @commandline ;; reac-pw) echo freereac ;; *) echo fedora ;; esac ;;
esac
X
printf '#!/bin/bash\nprintf "demo 1.0\\ndemo-extra 1.0\\n"\n' > "$work/rpmspec"
chmod +x "$work/rpm" "$work/dnf" "$work/rpmspec"
export FLOORS_RPM=$work/rpm FLOORS_DNF=$work/dnf FLOORS_RPMSPEC=$work/rpmspec
cat > "$work/spec" <<'X'
Name: demo
Requires: omx-contract
Requires: omx-dsp-wasm, python3
Requires: boot-contract
Requires: omx-contract-data = %{version}-%{release}
Requires: pkgconfig(omx-contract)
Requires: (omx-contract or omx-dsp-wasm)
Requires: not-installed
BuildRequires: omx-contract
Requires: plugin-hostd-contract
Requires: clap-devel, only-fedora
BuildRequires: plugin-hostd-contract
Requires: omx-contract%{?_isa}, python3%{?_isa}
Requires: omx-contract%{?_isa} = %{version}-%{release}
X
cp "$work/spec" "$work/spec.orig"
bash "$F" apply "$work/spec" > "$work/out"
grep -qx 'Requires: omx-contract >= 0.23.2' "$work/spec" || fail "the OpenMixer package got no floor"
grep -qx 'Requires: omx-dsp-wasm >= 0.34.2, python3' "$work/spec" || fail "a list: the OpenMixer name floored, the Fedora one left"
grep -qx 'Requires: boot-contract >= 0.1.0' "$work/spec" || fail "a local-file sibling (@commandline) got no floor"
grep -qx 'BuildRequires: omx-contract >= 0.23.2' "$work/spec" || fail "an installed BuildRequires of ours got no floor"
grep -qx 'Requires: plugin-hostd-contract >= 0.23.10' "$work/spec" || fail "a runtime-only Requires our repositories serve got no floor at the newest served (0.23.10)"
grep -qxF 'Requires: omx-contract%{?_isa} >= 0.23.2, python3%{?_isa}' "$work/spec" || fail "a name with %{?_isa} got no floor, or Fedora's got one"
for keep in 'Requires: omx-contract%{?_isa} = %{version}-%{release}' 'Requires: omx-contract-data = %{version}-%{release}' 'Requires: pkgconfig(omx-contract)' \
    'Requires: (omx-contract or omx-dsp-wasm)' 'Requires: not-installed' 'Requires: clap-devel, only-fedora' \
    'BuildRequires: plugin-hostd-contract'; do
    grep -qxF "$keep" "$work/spec" || fail "changed what it must leave: $keep"
done
grep -q 'floors: 6 generated' "$work/out" || fail "count line: $(cat "$work/out")"
grep -q 'floor: Requires plugin-hostd-contract >= 0.23.10 (not installed: the newest its openmixer and freereac repositories serve)' "$work/out" || fail "the served floor is not named as such: $(cat "$work/out")"
echo "ok   apply: OpenMixer names floored at the installed version, a runtime-only one at the newest served, BuildRequires at the installed one; the rest left as it is"

printf '%s\n' 'omx-contract' 'python3' 'libc.so.6()(64bit)' > "$work/bare.rpm.requires"
printf '%s\n' 'omx-contract >= 0.23.2' 'python3' > "$work/good.rpm.requires"
if bash "$F" check "$work/bare.rpm" > "$work/out" 2>&1; then fail "check passed a package requiring omx-contract bare"; fi
grep -q 'bare.rpm requires omx-contract with no version' "$work/out" || fail "check does not name it"
bash "$F" check "$work/good.rpm" > "$work/out" 2>&1 || fail "check refused a floored package: $(cat "$work/out")"
printf '%s\n' 'plugin-hostd-contract' 'clap-devel' > "$work/served.rpm.requires"
if bash "$F" check "$work/served.rpm" > "$work/out" 2>&1; then fail "check passed a package requiring a served OpenMixer package bare"; fi
grep -q 'served.rpm requires plugin-hostd-contract with no version' "$work/out" || fail "check does not name the served one"
! grep -q 'clap-devel' "$work/out" || fail "check refused a package installed from Fedora"
printf '%s\n' 'omx-contract(x86-64)' 'python3(x86-64)' 'libomx.so.0()(64bit)' > "$work/isa.rpm.requires"
if bash "$F" check "$work/isa.rpm" > "$work/out" 2>&1; then fail "check passed a package requiring omx-contract(x86-64) bare"; fi
grep -qF 'isa.rpm requires omx-contract(x86-64) with no version' "$work/out" || fail "check does not name the one with its architecture"
! grep -q 'python3\|libomx' "$work/out" || fail "check names what is not a package of ours: $(cat "$work/out")"
printf '%s\n' 'omx-contract(aarch-64) >= 0.23.2' > "$work/isa-good.rpm.requires"
bash "$F" check "$work/isa-good.rpm" > "$work/out" 2>&1 || fail "check refused a floored name with its architecture: $(cat "$work/out")"
echo "ok   check: an unversioned OpenMixer requirement fails, installed or only served; a floored one passes"

# weak dependencies: floored like the others, with the conflict that makes rpm honour the floor
cat > "$work/weak" <<'X'
Name: demo
Recommends: plugin-hostd
Recommends:     omx-contract%{?_isa}, python3
Recommends: demo-extra
Recommends: demo-extra = %{version}-%{release}
Recommends: openmixer-manual
Recommends: clap-nobody
Recommends: only-fedora
Recommends: (plugin-hostd or omx-contract)
Requires: plugin-hostd >= 0.26.0
Recommends: plugin-hostd-contract >= 0.24.0
Requires: python3 >= 3.0
Requires: demo-extra >= %{version}
X
cat > "$work/weak.want" <<'X'
Name: demo
Recommends: plugin-hostd >= 0.27.1
Conflicts: plugin-hostd < 0.27.1
Recommends:     omx-contract%{?_isa} >= 0.23.2, python3
Conflicts: omx-contract < 0.23.2
Recommends: demo-extra >= 1.0
Conflicts: demo-extra < 1.0
Recommends: demo-extra = %{version}-%{release}
Recommends: openmixer-manual
Recommends: clap-nobody
Recommends: only-fedora
Recommends: (plugin-hostd or omx-contract)
Requires: plugin-hostd >= 0.27.1
Recommends: plugin-hostd-contract >= 0.24.0
Conflicts: plugin-hostd-contract < 0.24.0
Requires: python3 >= 3.0
Requires: demo-extra >= %{version}
X
cp "$work/weak" "$work/weak.orig"
bash "$F" apply "$work/weak" > "$work/out" || fail "apply refused the weak dependencies: $(cat "$work/out")"
diff "$work/weak.want" "$work/weak" >&2 || fail "the weak dependencies are not as they must be (above: < wanted, > written)"
grep -q 'typed as 0.26.0, older than the set this is built against: raised' "$work/out" || fail "a raised floor is not said"
grep -q 'none for Recommends openmixer-manual: bare on purpose' "$work/out" || fail "a listed one is not said"
refused() { # <what> <line> <words of the refusal>
    printf 'Name: demo\n%s\n' "$2" > "$work/ref"; cp "$work/ref" "$work/ref.orig"
    if bash "$F" apply "$work/ref" > "$work/out" 2>&1; then fail "apply passed $1"; fi
    grep -qF "$3" "$work/out" || fail "the refusal of $1 does not name it: $(cat "$work/out")"
    cmp -s "$work/ref" "$work/ref.orig" || fail "a refused spec was changed"
}
refused 'a package of ours nobody serves' 'Recommends: omx-clap-host' 'Recommends omx-clap-host: no openmixer or freereac repository of this build serves it'
refused 'a macro as the floor of another package' 'Requires: plugin-hostd >= %{hostd}' 'Requires plugin-hostd >= %{hostd}: a macro cannot be compared'
echo "ok   apply: a Recommends of ours has its floor and its conflict, an older typed floor is raised, an unresolved one refused by name"

weakrpm() { printf '%s\n' "$2" > "$work/$1.rpm.recommends"; printf '%s\n' "$3" > "$work/$1.rpm.conflicts"; }
weakrpm wbare plugin-hostd ''; weakrpm wnoconf 'plugin-hostd >= 0.27.1' 'plugin-hostd < 0.26.1'
weakrpm wgood 'plugin-hostd >= 0.27.1' 'plugin-hostd < 0.27.1'; weakrpm wmanual openmixer-manual ''; weakrpm wother clap-nobody ''
if bash "$F" check "$work/wbare.rpm" > "$work/out" 2>&1; then fail "check passed a bare Recommends of ours"; fi
grep -q 'wbare.rpm recommends plugin-hostd with no version' "$work/out" || fail "check does not name the bare Recommends"
if bash "$F" check "$work/wnoconf.rpm" > "$work/out" 2>&1; then fail "check passed a floored Recommends with no conflict at the floor"; fi
grep -q 'wnoconf.rpm recommends plugin-hostd >= 0.27.1 and does not conflict' "$work/out" || fail "check does not name the missing conflict"
bash "$F" check "$work/wgood.rpm" "$work/wmanual.rpm" "$work/wother.rpm" > "$work/out" 2>&1 || fail "check refused a good one: $(cat "$work/out")"
echo "ok   check: a Recommends of ours that is bare, or has no conflict at its floor, fails"

# sabotage: an apply that writes the floor without the conflict: the arm above reads another file, and check refuses its package
# shellcheck disable=SC2016 # the pattern is the script's own literal text
sed 's/|| below+=.*$/|| :/' "$F" > "$work/actions-sab.sh"
! cmp -s "$F" "$work/actions-sab.sh" || fail "the conflict sabotage did not apply"
mkdir -p "$work/sab/build-rpm"; cp "$here/.github/actions/floors-bare.txt" "$work/sab/"; mv "$work/actions-sab.sh" "$work/sab/build-rpm/floors.sh"
cp "$work/weak.orig" "$work/weak"; bash "$work/sab/build-rpm/floors.sh" apply "$work/weak" > /dev/null
! diff -q "$work/weak.want" "$work/weak" >/dev/null || fail "the conflict sabotage did not take"
echo "ok   sabotage: without the conflict the weak arm goes red"

# REAC-MARK: FreeREAC's channel is a second one a build has to add. Without it nobody serves these names, and each is refused on a
# Recommends: and on a Requires: line; a stranger's name that only looks alike, and a BuildRequires: line, are left as they are
for r in reac-stageboxes libreac libreac-transport reac-pw-devel freereac-release; do
    refused "a Recommends of FreeREAC's $r nobody serves" "Recommends: $r" "Recommends $r: no openmixer or freereac repository of this build serves it"
    refused "a Requires of FreeREAC's $r nobody serves" "Requires: $r" "Requires $r: no openmixer or freereac repository of this build serves it"
done
refused 'a FreeREAC name with its architecture' 'Requires: libreac-transport%{?_isa}' 'Requires libreac-transport%{?_isa}: no openmixer or freereac'
alike() { # <floors.sh>
    printf '%s\n' 'Name: demo' 'Recommends: libreactor, reactphysics3d, freereaction' 'Requires: libreactor' 'BuildRequires: libreac-devel' \
        'Requires: reac-pw' > "$work/alike"
    bash "$1" apply "$work/alike" > "$work/out" 2>&1 &&
        [ "$(tail -n +2 "$work/alike")" = "$(printf '%s\n' 'Recommends: libreactor, reactphysics3d, freereaction' 'Requires: libreactor' 'BuildRequires: libreac-devel' 'Requires: reac-pw >= 1.0.46')" ]
}
alike "$F" || fail "a name that only looks like FreeREAC's, or a build one, is not left alone: $(cat "$work/out" "$work/alike")"
printf '%s\n' 'reac-stageboxes 1.2.3' > "$work/REAC-SET"
printf '%s\n' 'Name: demo' 'Requires: reac-stageboxes' > "$work/ref"
FLOORS_RELEASE_SET=$work/REAC-SET bash "$F" apply "$work/ref" > "$work/out" 2>&1 || fail "a FreeREAC package of the release set was refused: $(cat "$work/out")"
grep -qxF 'Requires: reac-stageboxes >= 1.2.3' "$work/ref" || fail "the release set's version is not the floor: $(cat "$work/ref")"
# a spec that makes the package itself (a repository of FreeREAC's) requires it with no channel at all: left as written
owned() { # <floors.sh>
    printf '%s\n' 'Name: reac-stageboxes' 'Version: 1.4.0' 'Requires: reac-stageboxes-data' '%package data' 'Summary: x' 'Requires: reac-stageboxes' > "$work/owned"
    cp "$work/owned" "$work/owned.want"
    printf '#!/bin/bash\nprintf "reac-stageboxes 1.4.0\\nreac-stageboxes-data 1.4.0\\n"\n' > "$work/rpmspec-owned"; chmod +x "$work/rpmspec-owned"
    FLOORS_RPMSPEC=$work/rpmspec-owned bash "$1" apply "$work/owned" > "$work/out" 2>&1 && cmp -s "$work/owned.want" "$work/owned"
}
owned "$F" || fail "a FreeREAC package the spec makes itself is not left alone: $(cat "$work/out" "$work/owned")"
echo "ok   apply: a FreeREAC name nobody serves is refused by name, required or recommended; the release set's version is its floor"

# sabotage: each guard taken out passes the line it stands for; a wider pattern refuses a stranger's name
mkdir -p "$work/reac/build-rpm"; cp "$here/.github/actions/floors-bare.txt" "$work/reac/"
broken() { # <what> <sed program>
    sed "$2" "$F" > "$work/reac/build-rpm/floors.sh"; ! cmp -s "$F" "$work/reac/build-rpm/floors.sh" || fail "the sabotage ($1) did not apply"
}
passes() { printf 'Name: demo\n%s\n' "$1" > "$work/ref"; bash "$work/reac/build-rpm/floors.sh" apply "$work/ref" > "$work/out" 2>&1; }
# shellcheck disable=SC2016 # the patterns are the script's own literal text
{
broken 'house without the FreeREAC names' 's/ || reac "$1"; }$/; }/'
passes 'Recommends: reac-stageboxes' || fail "sabotage: without the names a Recommends is still refused"
grep -q 'none for Recommends reac-stageboxes: not a package of ours' "$work/out" || fail "sabotage: the old silence is not back"
broken 'Requires not looked at' 's/\[ "$kind" = Requires \] && reac/false \&\& reac/'
passes 'Requires: reac-stageboxes' || fail "sabotage: without the Requires arm it is still refused"
broken 'the spec'"'"'s own packages not looked at' 's/ && \[ -z "$(own "$name")" \]; }; }/; }; }/'
if owned "$work/reac/build-rpm/floors.sh"; then fail "sabotage: without the exemption a package the spec makes itself still passes"; fi
grep -q 'Requires reac-stageboxes-data: no openmixer or freereac repository' "$work/out" || fail "sabotage: the refusal is not of the spec's own package"
broken 'a loose pattern' 's/^reac() {.*/reac() { [[ $1 =~ (lib|free)?reac ]]; }/'
if alike "$work/reac/build-rpm/floors.sh"; then fail "sabotage: a loose pattern left a stranger's name alone"; fi
}
echo "ok   sabotage: without the names, or without the Requires arm, a FreeREAC package passes bare; without the exemption a spec's own package is refused; a loose pattern refuses a stranger's"

# RELEASE-SET-MARK: a package of the same release set that no repository serves for this architecture yet has the list's version;
# an installed one, and one any repository serves, never takes it from the list
printf '%s\n' '# the set' 'omx-clap-host 0.45.2' 'plugin-hostd 0.30.0' 'omx-contract 9.9.9' 'only-fedora 9.9.9' 'libplugin-qualification-db 0.4.1' > "$work/RELEASE-SET"
printf '%s\n' 'Name: demo' 'Recommends: omx-clap-host' 'Recommends: plugin-hostd, omx-contract, only-fedora' 'Requires: libplugin-qualification-db%{?_isa}' \
    'Recommends: omx-clap-host >= 0.40' 'BuildRequires: omx-clap-host' > "$work/set.orig"
printf '%s\n' 'Name: demo' 'Recommends: omx-clap-host >= 0.45.2' 'Conflicts: omx-clap-host < 0.45.2' \
    'Recommends: plugin-hostd >= 0.27.1, omx-contract >= 0.23.2, only-fedora' 'Conflicts: plugin-hostd < 0.27.1' 'Conflicts: omx-contract < 0.23.2' \
    'Requires: libplugin-qualification-db%{?_isa} >= 0.4.1' 'Recommends: omx-clap-host >= 0.45.2' 'Conflicts: omx-clap-host < 0.45.2' 'BuildRequires: omx-clap-host' > "$work/set.want"
listed() { cp "$work/set.orig" "$work/set"; FLOORS_RELEASE_SET=$work/RELEASE-SET bash "$1" apply "$work/set" > "$work/out" 2>&1; }
listed "$F" || fail "a package of the release set was refused: $(cat "$work/out")"
diff "$work/set.want" "$work/set" >&2 || fail "the floors of the release set are not as they must be (above: < wanted, > written)"
grep -qF 'floor: Recommends omx-clap-host >= 0.45.2 (from the release set: not served for this architecture yet)' "$work/out" || fail "the log does not say the floor came from the release set: $(cat "$work/out")"
! grep -q 'plugin-hostd >= .*from the release set' "$work/out" || fail "a served one is said to come from the release set"
weakrpm lbare omx-clap-host ''; weakrpm lgood 'omx-clap-host >= 0.45.2' 'omx-clap-host < 0.45.2'
if FLOORS_RELEASE_SET=$work/RELEASE-SET bash "$F" check "$work/lbare.rpm" > "$work/out" 2>&1; then fail "check passed a bare Recommends of a package of the release set"; fi
grep -q 'lbare.rpm recommends omx-clap-host with no version' "$work/out" || fail "check does not name it: $(cat "$work/out")"
FLOORS_RELEASE_SET=$work/RELEASE-SET bash "$F" check "$work/lgood.rpm" > "$work/out" 2>&1 || fail "check refused a floor of the release set: $(cat "$work/out")"
unread() { # <what> <words>
    if listed "$F"; then fail "apply passed $1"; fi
    grep -qF "$2" "$work/out" || fail "$1 is not named: $(cat "$work/out")"
    cmp -s "$work/set" "$work/set.orig" || fail "$1: the spec was changed"
}
cp "$work/RELEASE-SET" "$work/set.list"
echo 'plugin-hostd-protocol >= 0.30.0' >> "$work/RELEASE-SET"; unread 'a line that is no version' 'not "<package> <version>" in the release set: plugin-hostd-protocol >= 0.30.0'
{ cat "$work/set.list"; echo 'omx-clap-host 0.45.3'; } > "$work/RELEASE-SET"; unread 'a package listed twice' 'the release set lists omx-clap-host twice'
grep -v omx-clap-host "$work/set.list" > "$work/RELEASE-SET"; unread 'a package in neither place' 'Recommends omx-clap-host: no openmixer or freereac repository of this build serves it and the release set does not list it'
rm "$work/RELEASE-SET"; unread 'a named list that is not there' "the release set $work/RELEASE-SET (FLOORS_RELEASE_SET) is not there"
cp "$work/set.list" "$work/RELEASE-SET"
# the place deps-set.sh keeps it is the place read when no variable names one
setdir=$(sed -n 's/^d=${DEPS_DIR:-\(.*\)}$/\1/p' "$here/.github/actions/devel-deps/deps-set.sh")
grep -qF "\${FLOORS_RELEASE_SET:-$setdir/RELEASE-SET}" "$F" || fail "floors.sh does not read the RELEASE-SET that deps-set.sh keeps in $setdir"
echo "ok   release set: read last, for what nobody serves; its floor has its conflict and is said; an unread line, a double, a missing file are refused"
sab() { # <name> <sed>: the arm above must read another file
    sed "$2" "$F" > "$work/sab/build-rpm/floors.sh"; ! cmp -s "$F" "$work/sab/build-rpm/floors.sh" || fail "the $1 sabotage did not apply"
    ! { listed "$work/sab/build-rpm/floors.sh" && cmp -s "$work/set.want" "$work/set"; } || fail "the $1 sabotage did not take"
}
sab 'list never read' 's/^    echo "${v:-$(listed "$1")}"$/    echo "$v"/'
sab 'list before the served one' 's/^    v=$(served "$1")$/    v=$(awk -v n="$1" "\\$1 == n { print \\$2 }" "$SET"); v=${v:-$(served "$1")}/'
sab "another repository's own taken from the list" 's/ || \[ -n "$("$DNF" -q repoquery --available .*)" \] || echo "$v"$/ || echo "$v"/'
echo "ok   sabotage: a list never read, read before the repositories, or read for a package another one serves turns the arm red"

# the install, with real packages and the real rpm and dnf: an old plugin-hostd beside a new console built by apply
if command -v rpmbuild >/dev/null && command -v dnf >/dev/null && command -v createrepo_c >/dev/null; then
    mk() { # <spec file> <repo dir>
        rpmbuild --quiet --define "_topdir $work/top" --define "_rpmdir $2" --define '_build_id_links none' -bb "$1" >"$work/rb.log" 2>&1 ||
            { cat "$work/rb.log" >&2; fail "cannot build $1"; }
    }
    hostd() { printf '%s\n' 'Name: plugin-hostd' "Version: $1" 'Release: 1' 'Summary: x' 'License: MIT' 'BuildArch: noarch' '%description' 'x' '%files'; }
    console() { printf '%s\n' 'Name: console' "Version: $1" 'Release: 1' 'Summary: x' 'License: MIT' 'BuildArch: noarch' "$2" '%description' 'x' '%files'; }
    for r in old new only; do mkdir -p "$work/repo-$r"; done
    hostd 0.26.1 > "$work/h1.spec"; mk "$work/h1.spec" "$work/repo-old"
    hostd 0.27.1 > "$work/h2.spec"; mk "$work/h2.spec" "$work/repo-new"
    console 0.1 'Recommends: plugin-hostd' > "$work/c1.spec"; mk "$work/c1.spec" "$work/repo-old"
    console 0.2 'Recommends: plugin-hostd' > "$work/c2.spec"
    printf '#!/bin/bash\nprintf "console 0.2\\n"\n' > "$work/rpmspec"
    bash "$F" apply "$work/c2.spec" > "$work/out"; mk "$work/c2.spec" "$work/repo-only"; mk "$work/c2.spec" "$work/repo-new"
    for r in old new only; do createrepo_c -q "$work/repo-$r"; done
    # <root> <repos> <dnf words>: dnf in a root of its own, with only the named repositories
    d() {
        local root=$1 repos=() r; for r in $2; do repos+=("--repofrompath=$r,file://$work/repo-$r" "--repo=$r"); done; shift 2
        dnf -y --installroot="$root" --releasever=1 --setopt=gpgcheck=0 --setopt=pkg_gpgcheck=0 --setopt=reposdir=/nonexistent --setopt=cachedir="$root.cache" \
            "${repos[@]}" "$@" > "$root.log" 2>&1
    }
    has() { rpm --root "$1" -qa --qf '%{NAME}-%{VERSION}\n' | sort | paste -sd' '; }
    start() { mkdir -p "$work/$1"; d "$work/$1" old install console plugin-hostd || { cat "$work/$1.log" >&2; fail "cannot install the old pair"; }; }
    if [ "$(id -u)" = 0 ]; then
        start up; d "$work/up" 'old new' upgrade console || { cat "$work/up.log" >&2; fail "the upgrade with the new package there failed"; }
        [ "$(has "$work/up")" = 'console-0.2 plugin-hostd-0.27.1' ] || fail "the old package was not moved up: $(has "$work/up")"
        start no; d "$work/no" 'old only' install console-0.2 && fail "the new console was installed beside the old package: $(has "$work/no")"
        [ "$(has "$work/no")" = 'console-0.1 plugin-hostd-0.26.1' ] || fail "a refused install changed something: $(has "$work/no")"
        grep -q 'conflicts with plugin-hostd < 0.27.1' "$work/no.log" || { cat "$work/no.log" >&2; fail "the refusal does not name the conflict"; }
        mkdir -p "$work/fresh"; d "$work/fresh" only install console || { cat "$work/fresh.log" >&2; fail "a fresh install without the recommended package failed"; }
        [ "$(has "$work/fresh")" = console-0.2 ] || fail "the fresh install holds $(has "$work/fresh")"
        echo "ok   install: the old package is moved up with the new one there, refused by name without it; a fresh install without it works"
    else echo "skip install arm: not root (CI's container is)"; fi
else echo "skip install arm: no rpmbuild, dnf or createrepo_c here (CI runs it)"; fi

# FreeREAC'"'"'s channel is added beside ours: its installed package is one of ours, and one it serves is floored at the newest
printf '%s\n' 'Name: demo' 'Requires: reac-pw' 'Requires: reac-pw-data' > "$work/spec"
bash "$F" apply "$work/spec" > "$work/out"
grep -qx 'Requires: reac-pw >= 1.0.46' "$work/spec" || fail "an installed package of a freereac repository got no floor"
grep -qx 'Requires: reac-pw-data >= 1.0.47' "$work/spec" || fail "a package a freereac repository serves got no floor at the newest served"
echo "ok   apply: a package of FreeREAC's channel is floored as ours are"
# sabotage: an apply that floors nothing leaves omx-contract bare, and the arm above would go red
# shellcheck disable=SC2016 # the pattern is the script's own literal text
sed 's/rest+="${rest:+, }$w >= $v"/rest+="${rest:+, }$w"/' "$F" > "$work/sab.sh"
cp "$work/spec.orig" "$work/spec"; bash "$work/sab.sh" apply "$work/spec" >/dev/null
! grep -qx 'Requires: omx-contract >= 0.23.2' "$work/spec" || fail "the sabotage did not take"
echo "ok   sabotage: without the floor the apply arm goes red"
# sabotage: a served() that answers nothing leaves the runtime-only dependency bare (plugin-qualify#238's defect)
# shellcheck disable=SC2016 # the pattern is the script's own literal text
sed 's/^    "\$DNF" -q repoquery --available /    true || "$DNF" -q repoquery --available /' "$F" > "$work/sab2.sh"
! cmp -s "$F" "$work/sab2.sh" || fail "the served sabotage did not apply"
cp "$work/spec.orig" "$work/spec"; bash "$work/sab2.sh" apply "$work/spec" >/dev/null
grep -qx 'Requires: plugin-hostd-contract' "$work/spec" || fail "the served sabotage did not take"
echo "ok   sabotage: without the served version the runtime-only arm goes red"
# sabotage: a string sort picks 0.23.9 over 0.23.10
sed 's/| sort -V | tail -1/| sort | tail -1/' "$F" > "$work/sab3.sh"
! cmp -s "$F" "$work/sab3.sh" || fail "the sort sabotage did not apply"
cp "$work/spec.orig" "$work/spec"; bash "$work/sab3.sh" apply "$work/spec" >/dev/null
grep -qx 'Requires: plugin-hostd-contract >= 0.23.9' "$work/spec" || fail "the sort sabotage did not take"
echo "ok   sabotage: a string sort floors at 0.23.9, the arm goes red"
# sabotage: a name with its architecture taken for no package of ours: bare in the spec, and the check passes it
# shellcheck disable=SC2016 # the pattern is the script's own literal text
sed 's/^    echo "\$n"$/    echo "$1"/' "$F" > "$work/sab4.sh"
! cmp -s "$F" "$work/sab4.sh" || fail "the architecture sabotage did not apply"
cp "$work/spec.orig" "$work/spec"; bash "$work/sab4.sh" apply "$work/spec" >/dev/null
grep -qxF 'Requires: omx-contract%{?_isa}, python3%{?_isa}' "$work/spec" || fail "the architecture sabotage did not take in apply"
bash "$work/sab4.sh" check "$work/isa.rpm" >/dev/null 2>&1 || fail "the architecture sabotage did not take in check"
echo "ok   sabotage: with <name>%{?_isa} read as no package both arms go red"
echo "build-rpm-floors.sh: all arms ok"
