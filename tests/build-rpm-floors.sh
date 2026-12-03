#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Generated lower-layer floors (.github#312, #399): floors.sh apply gives every bare Requires of an installed OpenMixer
# package (from an openmixer* repository or a local file) ">= <installed version>", a bare Requires the build root does
# not install but an openmixer* repository serves ">= <the newest served>" (by version order: 0.23.10 above 0.23.9),
# and every bare BuildRequires of an installed OpenMixer package its installed version; it leaves a third-party package
# (installed from Fedora, even one our channel also serves), a versioned name, a macro, a capability, a rich dependency
# and a name nobody of ours serves as they are. floors.sh check fails a built package requiring an OpenMixer package,
# installed or served, with no version and passes one with its floor. rpm and dnf are fakes.
# Sabotage: apply that writes no floor turns the omx-contract arm red; a served() that answers nothing turns the
# runtime-only arm red; a string sort in place of sort -V picks 0.23.9.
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
if [ "$1" = -qp ]; then cat "${3}.requires"; exit 0; fi
case ${@: -1} in
  omx-contract) echo 0.23.2 ;; omx-dsp-wasm) echo 0.34.2 ;; boot-contract) echo 0.1.0 ;; python3) echo 3.14.0 ;;
  clap-devel) echo 1.2.9 ;;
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
    esac ;;
  *) case ${@: -1} in omx-contract|omx-dsp-wasm) echo openmixer-testing-noarch ;; boot-contract) echo @commandline ;; *) echo fedora ;; esac ;;
esac
X
chmod +x "$work/rpm" "$work/dnf"
export FLOORS_RPM=$work/rpm FLOORS_DNF=$work/dnf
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
X
cp "$work/spec" "$work/spec.orig"
bash "$F" apply "$work/spec" > "$work/out"
grep -qx 'Requires: omx-contract >= 0.23.2' "$work/spec" || fail "the OpenMixer package got no floor"
grep -qx 'Requires: omx-dsp-wasm >= 0.34.2, python3' "$work/spec" || fail "a list: the OpenMixer name floored, the Fedora one left"
grep -qx 'Requires: boot-contract >= 0.1.0' "$work/spec" || fail "a local-file sibling (@commandline) got no floor"
grep -qx 'BuildRequires: omx-contract >= 0.23.2' "$work/spec" || fail "an installed BuildRequires of ours got no floor"
grep -qx 'Requires: plugin-hostd-contract >= 0.23.10' "$work/spec" || fail "a runtime-only Requires our repositories serve got no floor at the newest served (0.23.10)"
for keep in 'Requires: omx-contract-data = %{version}-%{release}' 'Requires: pkgconfig(omx-contract)' \
    'Requires: (omx-contract or omx-dsp-wasm)' 'Requires: not-installed' 'Requires: clap-devel, only-fedora' \
    'BuildRequires: plugin-hostd-contract'; do
    grep -qxF "$keep" "$work/spec" || fail "changed what it must leave: $keep"
done
grep -q 'floors: 5 generated' "$work/out" || fail "count line: $(cat "$work/out")"
grep -q 'floor: Requires plugin-hostd-contract >= 0.23.10 (not installed: the newest its openmixer repositories serve)' "$work/out" || fail "the served floor is not named as such: $(cat "$work/out")"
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
echo "ok   check: an unversioned OpenMixer requirement fails, installed or only served; a floored one passes"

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
echo "build-rpm-floors.sh: all arms ok"
