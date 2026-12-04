#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# A devel wave whose home is the cluster's package repository (repository variable OMX_DEVEL_HOME=pkgrepo; owner ruling
# 2026-12-04: development never depends on GitHub Pages; n28's candidate plugin-qualify#244 waited 30 minutes on a Pages
# deployment that never started, channel commit 7c2510e). Proves, on the workflows and actions as written:
#   - publish-rpms and publish-debs push NOTHING to the Pages channel for a devel level when devel-push is 'false' (the
#     channel-push of the devel tree is conditioned on it) and say so; the signed copies are still kept;
#   - build-rpm.yml and build-deb.yml pass devel-push false exactly for OMX_DEVEL_HOME=pkgrepo and a devel channel, and
#     their install check from Pages does not run for such a run (nothing was published there to install);
#   - every call of add-openmixer that adds a devel channel, in every workflow, passes devel-home from OMX_DEVEL_HOME and
#     its URL and the cluster CA, and add-openmixer reads the wave's tree (and its bases first) from devel-home-url when it
#     is pkgrepo, refusing a pkgrepo home with no URL by name (never a silent read of Pages);
# Sabotage: a publish-rpms whose devel push ignores devel-push makes the first arm red.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
cat > "$t/check.py" <<'PY'
import glob, os, re, sys, yaml
root = sys.argv[1]; only = sys.argv[2] if len(sys.argv) > 2 else ""
A = lambda n: os.path.join(root, ".github/actions", n, "action.yml")
W = lambda n: os.path.join(root, ".github/workflows", n)
bad = []
def need(c, msg):
    if not c: bad.append(msg)
# 1. the publish actions: the devel push is conditioned on devel-push, a notice says nothing is pushed
for kind in ("rpms", "debs"):
    path = only if only and kind == "rpms" else A("publish-" + kind)
    d = yaml.safe_load(open(path))
    need(d["inputs"].get("devel-push", {}).get("default") == "true", f"publish-{kind}: devel-push defaults to 'true' (every other caller unchanged)")
    steps = d["runs"]["steps"]
    pd = [s for s in steps if s.get("id") == "push-devel"]
    need(len(pd) == 1 and "inputs.devel-push != 'false'" in str(pd[0].get("if", "")), f"publish-{kind}: push-devel pushes to Pages whatever devel-push says")
    note = [s for s in steps if "inputs.devel-push == 'false'" in str(s.get("if", "")) and "channel-push" not in str(s.get("uses", ""))]
    need(len(note) == 1 and "nothing is pushed to the Pages channel" in note[0].get("run", ""), f"publish-{kind}: no notice that a pkgrepo devel home pushed nothing")
    keep = [s for s in steps if s.get("name") == "Keep the signed copies"]
    need(not keep or "devel-push" not in str(keep[0].get("if", "")), f"publish-{kind}: the signed copies must be kept for wave-channel.sh")
# 2. the build workflows: devel-push false exactly for pkgrepo + a devel channel; the Pages install check skipped then
for kind in ("rpm", "deb"):
    d = yaml.safe_load(open(W(f"build-{kind}.yml")))
    pub = d["jobs"]["publish"]["steps"]
    st = [s for s in pub if s.get("id") == "staged"][0]["with"]
    need(st.get("devel-push") == "${{ !(vars.OMX_DEVEL_HOME == 'pkgrepo' && needs.preflight.outputs.devel-channel != '') }}", f"build-{kind}: the staged publish's devel-push is {st.get('devel-push')!r}")
    vif = str(d["jobs"]["verify"].get("if", ""))
    need("!(vars.OMX_DEVEL_HOME == 'pkgrepo' && needs.preflight.outputs.devel-channel != ''" in vif, f"build-{kind}: verify installs from Pages for a pkgrepo devel run")
# 3. every add-openmixer call that adds a devel channel passes the home and the CA
for f in sorted(glob.glob(W("*.yml"))):
    d = yaml.safe_load(open(f))
    for jn, job in (d.get("jobs") or {}).items():
        for s in job.get("steps") or []:
            w = s.get("with") or {}
            if "add-openmixer" in str(s.get("uses", "")) and "devel-channel" in w:
                need(w.get("devel-home") == "${{ vars.OMX_DEVEL_HOME }}" and w.get("devel-home-url") == "${{ vars.OMX_DEVEL_HOME_URL }}" and w.get("cluster-ca") == "${{ vars.OMX_CLUSTER_CA_PEM }}",
                     f"{os.path.basename(f)} job {jn}: add-openmixer adds a devel channel without devel-home/devel-home-url/cluster-ca")
# 4. add-openmixer: the wave's tree and its bases are read from devel-home-url for pkgrepo
d = yaml.safe_load(open(A("add-openmixer")))
need("devel-home-url" in d["inputs"] and not d["inputs"]["devel-home-url"].get("default"), "add-openmixer: devel-home-url has a default (it is the organisation's variable)")
guard = [s for s in d["runs"]["steps"] if str(s.get("if", "")) == "inputs.devel-home == 'pkgrepo' && inputs.devel-channel != '' && inputs.devel-home-url == ''"]
need(len(guard) == 1 and "exit 1" in guard[0]["run"], "add-openmixer: pkgrepo without devel-home-url is not refused (it would read Pages)")
expr = "${{ inputs.devel-home == 'pkgrepo' && inputs.devel-home-url || inputs.base-url }}"
dv = [s for s in d["runs"]["steps"] if str(s.get("if", "")).startswith("inputs.devel-channel != ''")]
db = [s for s in d["runs"]["steps"] if str(s.get("if", "")).startswith("inputs.devel-base != ''")]
need(len(dv) == 1 and dv[0]["env"].get("BASE_URL") == expr, "add-openmixer: the devel tree is not read from devel-home-url for pkgrepo")
need(len(db) == 1 and db[0]["env"].get("BASE_URL") == expr and db[0]["env"].get("PAGES_URL") == "${{ inputs.base-url }}", "add-openmixer: the base waves are not read from devel-home-url (then Pages) for pkgrepo")
ca = [s for s in d["runs"]["steps"] if "inputs.cluster-ca != ''" in str(s.get("if", ""))]
need(len(ca) == 1 and "update-ca-trust" in ca[0]["run"] and "update-ca-certificates" in ca[0]["run"], "add-openmixer: the cluster CA is not added for both families")
for b in bad: print("FAIL", b)
sys.exit(1 if bad else 0)
PY
python3 -I "$t/check.py" "$here" && echo "ok   a pkgrepo devel home: nothing pushed to Pages, no Pages install check, every devel read from the cluster"
# SABOTAGE: the devel push of publish-rpms without its devel-push condition (the old path: every devel publish goes to Pages)
sed "s/ \&\& inputs.devel-push != 'false'//" "$here/.github/actions/publish-rpms/action.yml" > "$t/sab.yml"
cmp -s "$t/sab.yml" "$here/.github/actions/publish-rpms/action.yml" && { echo "FAIL the sabotage did not apply"; exit 1; }
if python3 -I "$t/check.py" "$here" "$t/sab.yml" > "$t/sab.out"; then echo "FAIL SABOTAGE: a publish-rpms that pushes to Pages for a pkgrepo home passed"; exit 1; fi
grep -q 'push-devel pushes to Pages whatever devel-push says' "$t/sab.out" && echo "ok   SABOTAGE: the devel push without its devel-push condition is red, named"
