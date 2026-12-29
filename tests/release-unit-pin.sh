#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# A release unit's tag reads its OWN members' versions (add-openmixer unit-pin.sh). plugin-hostd v0.23.9's tag, in the
# unit plugin-hostd=0.23.9,plugin-db-qualification=0.1.10 (2026-12-04, run 47290474040), installed
# libplugin-qualification-db 0.1.11 from staging, a later wave's, and failed its %check on generated docs. Proves:
#   - rpm: every other version of a member's packages is excluded, the unit's own and other sources' kept;
#   - deb: a member's packages (by Source, else Package) are pinned to the unit's version at 1001;
#   - a member no channel holds at its version, and a malformed token, are refused by name; an empty unit does nothing;
#   - every add-openmixer step of build-rpm.yml and build-deb.yml passes the unit on a tag;
#   - sabotage: each write dropped, its arm goes red.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
UP=$here/.github/actions/add-openmixer/unit-pin.sh
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
pass=0
ok() { pass=$((pass + 1)); }
fail() { echo "FAIL: $*"; exit 1; }
printf '%s\n' \
  'libplugin-qualification-db 0.1.10 plugin-qualification-records-0.1.10-2026112803.fc45.src.rpm' \
  'libplugin-qualification-db 0.1.11 plugin-qualification-records-0.1.11-2026112803.fc45.src.rpm' \
  'libplugin-qualification-db-devel 0.1.11 plugin-qualification-records-0.1.11-2026112803.fc45.src.rpm' \
  'libplugin-qualification-db-devel 0.1.10 plugin-qualification-records-0.1.10-2026112803.fc45.src.rpm' \
  'plugin-hostd-contract 0.23.9 plugin-hostd-0.23.9-1.fc45.src.rpm' \
  'plugin-hostd-contract 0.23.10 plugin-hostd-0.23.10-1.fc45.src.rpm' \
  'libomx-domain 0.25.1 omx-domain-0.25.1-1.fc45.src.rpm' \
  'libomx-domain 0.25.2 omx-domain-0.25.2-1.fc45.src.rpm' > "$t/rpm.txt"
U=plugin-hostd=0.23.9,plugin-db-qualification=0.1.10,plugin-qualification-records=0.1.10
run_rpm() { : > "$t/dnf.conf"; UP_KIND=rpm UP_RPM_LIST=$t/rpm.txt UP_DNF_CONF=$t/dnf.conf bash "${2:-$UP}" "$1" > "$t/out" 2>&1; }
run_rpm "$U" || fail "rpm: the unit refused: $(cat "$t/out")"; ok
grep -q '^excludepkgs=' "$t/dnf.conf" || fail "rpm: no excludepkgs written"; ok
for x in 'libplugin-qualification-db-0.1.11-\*' 'libplugin-qualification-db-devel-0.1.11-\*' 'plugin-hostd-contract-0.23.10-\*'; do
  grep -q "excludepkgs=.*$x" "$t/dnf.conf" || fail "rpm: $x not excluded"; ok
done
! grep -q '0\.1\.10\|0\.23\.9\|omx-domain' "$t/dnf.conf" || fail "rpm: the unit's own versions or another source excluded: $(cat "$t/dnf.conf")"; ok
run_rpm plugin-qualification-records=0.1.12 && fail "rpm: a version no channel holds passed"
grep -q 'no channel holds plugin-qualification-records at 0.1.12' "$t/out" || fail "rpm: the refusal does not name it"; ok
grep -q 'plugin-db-qualification names no rpm source here' <(run_rpm "$U"; cat "$t/out") || fail "rpm: the repository token is not noted"; ok
run_rpm 'bad token' && fail "a malformed token passed"; grep -q "is not <source>=<version>" "$t/out" || fail "malformed: not named"; ok
UP_KIND=rpm UP_RPM_LIST=$t/rpm.txt UP_DNF_CONF=$t/none.conf bash "$UP" '' || fail "an empty unit failed"; [ ! -e "$t/none.conf" ] || fail "an empty unit wrote"; ok
# deb
mkdir -p "$t/lists"
cat > "$t/lists/staging_Packages" <<'X'
Package: libplugin-qualification-db0
Source: plugin-db-qualification
Version: 0.1.10-2026112803

Package: libplugin-qualification-db0
Source: plugin-db-qualification
Version: 0.1.11-2026112803

Package: plugin-hostd
Version: 0.23.9

Package: plugin-hostd
Version: 0.23.10

Package: libomx-domain0
Source: omx-domain
Version: 0.25.2
X
run_deb_nodnf() { rm -f "$t/prefs"; UP_KIND=deb UP_APT_LISTS=$t/lists UP_APT_PREFS=$t/prefs bash "${2:-$UP}" "$1" > "$t/out" 2>&1; }
run_deb_nodnf "$U" || fail "deb: the unit refused: $(cat "$t/out")"; ok
{ grep -qx 'Package: libplugin-qualification-db0' "$t/prefs" && grep -qx 'Pin: version 0.1.10\*' "$t/prefs"; } || fail "deb: pqdb not pinned: $(cat "$t/prefs")"; ok
{ grep -qx 'Package: plugin-hostd' "$t/prefs" && grep -qx 'Pin: version 0.23.9\*' "$t/prefs"; } || fail "deb: hostd not pinned"; ok
grep -q 'Pin-Priority: 1001' "$t/prefs" || fail "deb: not above every other version"; ok
! grep -q omx-domain "$t/prefs" || fail "deb: another source pinned"; ok
run_deb_nodnf plugin-db-qualification=0.1.12 && fail "deb: a version no channel holds passed"
grep -q 'no channel holds plugin-db-qualification at 0.1.12' "$t/out" || fail "deb: the refusal does not name it"; ok
# the workflows pass the unit to every add-openmixer step
python3 -I - "$here" <<'PY' || fail "a workflow step does not pass the unit"
import sys, yaml
root = sys.argv[1]; bad = []
sys.path.insert(0, f"{root}/tests"); from channel_steps import first_channel, second_problems
for wf in ("build-rpm", "build-deb"):
    y = yaml.safe_load(open(f"{root}/.github/workflows/{wf}.yml"))
    for j, job in y["jobs"].items():
        bad += second_problems(job.get("steps", []), f"{wf}.yml job {j}")
        for s in first_channel(job.get("steps", [])):
            u = str((s.get("with") or {}).get("unit", ""))
            if "vars.OMX_RELEASE_UNIT" not in u or "refs/tags/" not in u:
                bad.append(f"{wf}.yml job {j}: add-openmixer without the unit")
print("\n".join(bad)); sys.exit(1 if bad else 0)
PY
ok
# sabotage: each write dropped, its arm goes red
for m in UNIT-PIN-RPM-MARK UNIT-PIN-DEB-MARK; do
  sed "/# $m\$/s/>> \"\\\$[a-z]*\"/>> \/dev\/null/" "$UP" > "$t/sab-$m.sh"
  ! cmp -s "$UP" "$t/sab-$m.sh" || fail "sabotage $m did not apply"
done
run_rpm "$U" "$t/sab-UNIT-PIN-RPM-MARK.sh" || true
! grep -q '^excludepkgs=' "$t/dnf.conf" || fail "sabotage rpm: still excluded"; ok
run_deb_nodnf "$U" "$t/sab-UNIT-PIN-DEB-MARK.sh" || true
! grep -q 'Pin:' "$t/prefs" 2>/dev/null || fail "sabotage deb: still pinned"; ok
echo "release-unit-pin: $pass checks ok"
