#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The binary packages a DEB build must produce come from debian/control (#421), offline. Every caller that shipped
# more than one binary typed binary-names by hand, a copy of debian/control's Package: stanzas, and the copies drifted:
# openmixer's missed openmixer-mcp, omx-plugins' named three of twelve, so a binary nobody listed was never checked.
# Proves:
#   - .github/actions/binary-names/names.py reads every Package: stanza and keeps, per architecture, those whose
#     Architecture: covers it (any, all, linux-any, any-<arch>, linux-<arch>, <arch>); the Source stanza, comments,
#     continuation lines and field-name case do not change the answer; an explicit list wins on every architecture;
#     a missing control file with no explicit list is refused by name, a control file with no binary too;
#   - build-deb.yml derives the list once, in the preflight, after its checkout and before the matrix step, and every
#     reader (the catch-up names, the bump check, the release preflight, the build check, both install checks) reads
#     that one value: inputs.binary-names is read by the derivation alone;
#   - sabotage, each on a copy: the architecture filter disabled (an arm64-only binary is demanded on amd64), and a
#     build check that reads inputs.binary-names again; each goes red.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0
no() { echo "FAIL $*"; fail=1; }
yes() { echo "ok   $*"; }
same() { if [ "$1" = "$2" ]; then yes "$3"; else no "$3: got '$1', want '$2'"; fi; } # <got> <want> <what>
tool=${BINARY_NAMES_TOOL:-$here/.github/actions/binary-names/names.py}
wf=${BUILD_DEB_WORKFLOW:-$here/.github/workflows/build-deb.yml}

cat > "$t/control" <<'CTL'
# a comment line is no field
Source: demo
Section: sound
Build-Depends: debhelper-compat (= 13),
 libfoo-dev

Package: demo
Architecture: all
Description: the metapackage
 Package: not-a-stanza
 a continuation line that looks like a field is part of the description

package: libdemo0
ARCHITECTURE: any
Description: lower and upper case field names

Package: demo-linux
Architecture: linux-any
Description: linux-any

Package: demo-pi
Architecture: arm64
Description: one architecture

Package: demo-arm-wild
Architecture: any-arm64
Description: any-<arch>

Package: demo-two
Architecture: amd64 arm64
Description: a list

Package: demo-x86
Architecture: linux-amd64
Description: linux-<arch>
CTL

run() { python3 -I "$tool" "$@"; }

got=$(run --control "$t/control" --arches '["amd64", "arm64"]')
want_amd='demo libdemo0 demo-linux demo-two demo-x86'
want_arm='demo libdemo0 demo-linux demo-pi demo-arm-wild demo-two'
want_all='demo libdemo0 demo-linux demo-pi demo-arm-wild demo-two demo-x86'
by=$(sed -n 's/^by-arch=//p' <<< "$got") all=$(sed -n 's/^all=//p' <<< "$got")
pick() { python3 -I -c 'import json,sys; print(json.loads(sys.argv[1]).get(sys.argv[2], "<none>"))' "$by" "$1"; }
same "$(pick amd64)" "$want_amd" "amd64: the any, all, linux-any, <arch> and linux-<arch> binaries"
same "$(pick arm64)" "$want_arm" "arm64: the any, all, linux-any, <arch> and any-<arch> binaries"
same "$all" "$want_all" "all: every stanza once, in control order"

got=$(run --control "$t/control" --arches '["amd64", "arm64"]' --names 'demo libdemo-*')
by=$(sed -n 's/^by-arch=//p' <<< "$got") all=$(sed -n 's/^all=//p' <<< "$got")
same "$(pick amd64) | $(pick arm64) | $all" 'demo libdemo-* | demo libdemo-* | demo libdemo-*' "an explicit list wins on every architecture"

if out=$(run --control "$t/absent" --arches '["amd64"]' 2>&1); then no "a missing control file passed: $out"
elif grep -q "$t/absent" <<< "$out"; then yes "a missing control file is refused by name"
else no "a missing control file is refused without its name: $out"; fi
printf 'Source: empty\n' > "$t/empty"
if out=$(run --control "$t/empty" --arches '["amd64"]' 2>&1); then no "a control file with no binary passed: $out"
else yes "a control file with no binary is refused"; fi
got=$(run --control "$t/absent" --arches '["amd64"]' --names 'only')
same "$(sed -n 's/^all=//p' <<< "$got")" only "an explicit list needs no control file (bootstrap-only)"

# ---- the workflow reads the one derived value
cat > "$t/wiring.py" <<'PY'
import re, sys, yaml
src = open(sys.argv[1]).read()
j = yaml.safe_load(src)["jobs"]
steps = j["preflight"]["steps"]
ids = [s.get("id") or s.get("uses") or s.get("name") for s in steps]
co = next(i for i, s in enumerate(steps) if str(s.get("uses", "")).startswith("actions/checkout"))
nm = next(i for i, s in enumerate(steps) if s.get("id") == "names")
mx = next(i for i, s in enumerate(steps) if s.get("id") == "matrix")
assert co < nm < mx, f"the derivation is not after the checkout and before the matrix: checkout {co}, names {nm}, matrix {mx}"
assert "binary-names" in str(steps[nm].get("uses", "")), f"the names step does not run the binary-names action: {steps[nm]}"
reads = [m.start() for m in re.finditer(r"inputs\.binary-names", src)]
assert len(reads) == 1, f"inputs.binary-names is read {len(reads)} times; only the derivation reads it"
out = j["preflight"]["outputs"]
assert "steps.names.outputs" in out.get("binary-names", "") and "steps.names.outputs" in out.get("binary-names-by-arch", ""), "the preflight does not export the derived names"
def env_of(job, name):
    return next(s for s in j[job]["steps"] if s.get("name") == name).get("env", {})
assert "steps.names.outputs.all" in steps[mx]["with"]["names"], "the catch-up names are not the derived list"
for s in steps:
    w = s.get("with") or {}
    if "packages" in w:
        assert "steps.names.outputs.all" in w["packages"], f"{s.get('uses')} reads packages {w['packages']}"
b = env_of("build", "Refuse an empty build, and one of another architecture")["BINARIES"]
assert "needs.preflight.outputs.binary-names-by-arch" in b and "matrix.arch" in b, f"the build check reads {b}"
for n in ("Install the new version from the channel", "Install the staged build of this commit from the staging channel"):
    v = env_of("verify", n)["BINARIES"]
    assert "needs.preflight.outputs.binary-names-by-arch" in v and "matrix.arch" in v, f"{n} reads {v}"
for job in ("build", "verify"):
    for s in j[job]["steps"]:
        r = s.get("run") or ""
        assert "BINARIES:-" not in r, f"{job}: '{s.get('name')}' still falls back to the source package name"
PY
if out=$(python3 -I "$t/wiring.py" "$wf" 2>&1); then yes "build-deb.yml: one derivation, every reader reads it"; else no "build-deb.yml wiring: $out"; fi

# ---- sabotage
if [ -z "${BINARY_NAMES_SABOTAGE:-}" ]; then
    sed 's/^\(\s*\)return any(w in .*/\1return True/' "$tool" > "$t/sab.py"
    cmp -s "$tool" "$t/sab.py" && no "sabotage: the architecture filter line was not found"
    if BINARY_NAMES_SABOTAGE=1 BINARY_NAMES_TOOL=$t/sab.py bash "$0" >/dev/null 2>&1; then no "sabotage: no architecture filter passes"
    else yes "sabotage: no architecture filter is red"; fi
    sed '/^  build:/,/^  publish-go:/ s|BINARIES: \${{ fromJSON(needs.preflight.outputs.binary-names-by-arch)\[matrix.arch\] }}|BINARIES: ${{ inputs.binary-names }}|' "$wf" > "$t/sab.yml"
    cmp -s "$wf" "$t/sab.yml" && no "sabotage: the build check line was not found"
    if BINARY_NAMES_SABOTAGE=1 BUILD_DEB_WORKFLOW=$t/sab.yml bash "$0" >/dev/null 2>&1; then no "sabotage: a build check reading inputs.binary-names passes"
    else yes "sabotage: a build check reading inputs.binary-names is red"; fi
fi
exit $fail
