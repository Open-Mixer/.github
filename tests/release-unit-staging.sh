#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# A true build cycle released as ONE unit (the production gate, 2026-11-29): plugin-db-qualification
# v0.1.4's tag run (46279264273) failed "No match for argument: plugin-hostd-contract" and plugin-hostd v0.22.4's (46273291536)
# "No match for argument: libplugin-qualification-db-devel": each tag build reads the channel root alone, and neither
# member is there. While the repository variable OMX_RELEASE_UNIT names the unit (the gate sets it on every member for
# the unit's runs and deletes it after), a tag run of build-rpm.yml and build-deb.yml reads the staging channel beside
# the root, in the build and in its install check, so each member builds and installs against the unit's staged copies,
# the same bytes staging serves; so does its unit dry run (a workflow_dispatch of each member's release.yml while the
# variable is set: a standalone dry run of a member cannot pass, the partner is not in the root). Proves:
#   - both workflows' build step, its dry assembly (which reads the channel the build read) and the install-check step
#     add the staging channel on a tag exactly when OMX_RELEASE_UNIT
#     is set, and never on a tag without it;
#   - sabotage: the clause removed from one, the arm goes red.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
judge() { # <tree>: exit 1 naming each step that does not read staging on a unit's tag
python3 -I - "$1" <<'PY'
import re, sys, yaml
root = sys.argv[1]
sys.path.insert(0, f"{root}/tests"); from channel_steps import first_channel, second_problems
unit = "((startsWith(github.ref,'refs/tags/')||github.event_name=='workflow_dispatch')&&vars.OMX_RELEASE_UNIT!='')"
bad = []
for wf in ("build-rpm", "build-deb"):
    y = yaml.safe_load(open(f"{root}/.github/workflows/{wf}.yml"))
    steps = [(j, s) for j, job in y["jobs"].items() for s in first_channel(job.get("steps", []))]
    for j, job in y["jobs"].items():
        bad += second_problems(job.get("steps", []), f"{wf}.yml job {j}")
    if len(steps) != 2:
        bad.append(f"{wf}.yml: {len(steps)} add-openmixer steps, want 2 (the build and the install check)"); continue
    for j, s in steps:
        st = str(s.get("with", {}).get("staging", "")).replace(" ", "")
        if unit not in st:
            bad.append(f"{wf}.yml job {j}: add-openmixer staging does not read the unit's staging on a tag: {st}")
        cond = str(s.get("if", "")).replace(" ", "")
        if cond and unit not in cond:
            bad.append(f"{wf}.yml job {j}: the add-openmixer step does not run on a unit's tag: {cond}")
    asm = [s for job in y["jobs"].values() for s in job.get("steps", []) if str(s.get("with", {}).get("sign", "")) == "false" and "staging" in s.get("with", {})]
    for s in asm:
        if unit not in str(s["with"]["staging"]).replace(" ", ""):
            bad.append(f"{wf}.yml: the dry assembly does not read the unit's staging, as its build did: {s['with']['staging']}")
print("\n".join("FAIL " + b for b in bad) if bad else "ok   a unit's tag run reads the staging channel in the build, its dry assembly and the install check of both workflows")
sys.exit(1 if bad else 0)
PY
}
judge "$here"
mkdir -p "$t/s/.github/workflows"
cp "$here/.github/workflows/build-deb.yml" "$t/s/.github/workflows/"
sed "s/ || ((startsWith(github.ref, 'refs\/tags\/') || github.event_name == 'workflow_dispatch') \&\& vars.OMX_RELEASE_UNIT != '')//g" "$here/.github/workflows/build-rpm.yml" > "$t/s/.github/workflows/build-rpm.yml"
cmp -s "$here/.github/workflows/build-rpm.yml" "$t/s/.github/workflows/build-rpm.yml" && { echo "FAIL sabotage: nothing removed"; exit 1; }
if judge "$t/s" > "$t/out" 2>&1; then echo "FAIL sabotage: build-rpm.yml without the unit clause passed"; exit 1; fi
grep -q 'build-rpm.yml job' "$t/out" && echo "ok   sabotage: build-rpm.yml without the unit clause is red by name"
echo "release-unit-staging: ok"
