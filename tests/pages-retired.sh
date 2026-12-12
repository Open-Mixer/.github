#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# GitHub Pages is retired for devel AND staging, and production is written by our hosts to pkg.0cs.lan (owner 2026-12-11;
# the public publish is a later step of its own). Proves, for build-rpm.yml and build-deb.yml with the defaults:
#   - target-repo is empty and channel-url is https://pkg.0cs.lan;
#   - no job reads the Pages tree: the devel bump check does not run, and the release preflight, with no target, exits
#     before any Pages read or PAGES_TOKEN check (a tag release too);
#   - neither publish job runs; no job uses pages-live: the live wait is channel-live on channel-url, and it runs for a
#     tag release and a staged candidate only, never for a pull request or a push;
#   - the install check installs from channel-url after that wait;
#   - with a target-repo (a public publish) the Pages route is the one it was: publish runs, the bump check runs.
# Sabotage: the old Pages default, the bump check without its target guard, pages-live back, a live wait on a pull
# request, or a preflight that reads Pages with no target each go red.
#
#   pages-retired.sh [root]
set -euo pipefail
root=$(readlink -f "${1:-$(dirname "$(readlink -f "$0")")/..}")
check() { python3 -I - "$1/.github/workflows/build-rpm.yml" "$1/.github/workflows/build-deb.yml" "$1/.github/actions/release-preflight/action.yml" <<'PY'
import re, subprocess, sys, tempfile, yaml

def ev(expr, ctx):
    e = str(expr).strip()
    if e.startswith("${{") and e.endswith("}}"):
        e = e[3:-2]
    toks = re.findall(r"startsWith|cancelled\(\)|always\(\)|\(|\)|,|==|!=|&&|\|\||!|'[^']*'|[A-Za-z_][A-Za-z0-9_.-]*", e)
    out = []
    for t in toks:
        if t == "&&": out.append(" and ")
        elif t == "||": out.append(" or ")
        elif t == "!": out.append(" not ")
        elif t == "startsWith": out.append(" sw")
        elif t == "cancelled()": out.append(" False ")
        elif t == "always()": out.append(" True ")
        elif t in ("==", "!=", "(", ")", ","): out.append(f" {t} ")
        elif t.startswith("'"): out.append(repr(t[1:-1]))
        elif t in ("true", "false"): out.append(repr(t == "true"))
        else:
            out.append(repr(ctx.get(t, "")))
    return eval("".join(out), {"__builtins__": {}, "sw": lambda a, b: str(a).lower().startswith(str(b).lower())})

def truthy(v):
    return v not in (False, None, "", "false", 0)

fails = []
RUNS = {  # event, ref, base_ref, staged, publish, candidate-version
    "a pull request into devel": ("pull_request", "refs/pull/1/merge", "devel", False, False, ""),
    "a pull request into main": ("pull_request", "refs/pull/1/merge", "main", False, False, ""),
    "a push of a lane branch": ("push", "refs/heads/lane/x", "", False, False, ""),
    "a tag release": ("push", "refs/tags/v1.2.0", "", False, True, ""),
    "a staged candidate": ("workflow_dispatch", "refs/heads/devel", "", True, False, "1.2.0"),
}
for wf in sys.argv[1:3]:
    kind = "rpm" if wf.endswith("build-rpm.yml") else "deb"
    text = open(wf).read()
    doc = yaml.safe_load(text)
    on = doc.get("on", doc.get(True))
    ins = on["workflow_call"]["inputs"]
    if ins["target-repo"].get("default") != "":
        fails.append(f"{wf}: target-repo defaults to {ins['target-repo'].get('default')!r}, not empty: the Pages route is on")
    if ins.get("channel-url", {}).get("default") != "https://pkg.0cs.lan":
        fails.append(f"{wf}: channel-url does not default to https://pkg.0cs.lan")
    if "pages-live@" in text:
        fails.append(f"{wf}: a job still waits for a Pages deployment (pages-live)")
    jobs = doc["jobs"]
    live = jobs["live"]
    uses = [s.get("uses", "") for s in live["steps"]]
    if not any(u.startswith("Open-Mixer/.github/.github/actions/channel-live@") for u in uses):
        fails.append(f"{wf}: the live job is not channel-live")
    w = [s for s in live["steps"] if "channel-live@" in s.get("uses", "")]
    bump = [s for s in jobs["preflight"]["steps"] if "devel-bump-check@" in str(s.get("uses", ""))][0]
    for target in ("", "Open-Mixer/open-mixer.github.io"):
        for run, (event, ref, base, staged, publish, cand) in RUNS.items():
            c = {"github.event_name": event, "github.ref": ref, "github.base_ref": base, "inputs.staged": staged,
                 "inputs.publish": publish, "inputs.target-repo": target, "inputs.channel-url": "https://pkg.0cs.lan",
                 "inputs.base-url": "https://www.openmixer.org", "inputs.runner": "omx-host", "inputs.arm-runner": "omx-host-arm",
                 "needs.preflight.result": "success", "needs.preflight.outputs.count": "1", "needs.preflight.outputs.skip": "false",
                 "needs.preflight.outputs.candidate-version": cand, "needs.build.result": "success", "inputs.stage": "all",
                 "needs.publish.result": "skipped", "needs.publish-release.result": "skipped", "needs.live.result": "success",
                 "inputs.verify-install": True, "matrix.arch": "x86_64", "github.repository": "Open-Mixer/omx-a",
                 "github.event.pull_request.head.repo.full_name": "Open-Mixer/omx-a", "github.event.repository.private": False}
            pub = truthy(ev(jobs["publish"]["if"], c)) or truthy(ev(jobs["publish-go"]["if"], c))
            if target == "" and pub:
                fails.append(f"{wf}: {run}: a publish job runs with no target-repo")
            lv = truthy(ev(live["if"], c))
            want_live = target == "" and (run in ("a tag release", "a staged candidate"))
            if target == "" and lv != want_live:
                fails.append(f"{wf}: {run}: the live wait runs={lv}, want {want_live}")
            if target == "" and lv:
                if ev(w[0]["with"]["url"], c) != "https://pkg.0cs.lan":
                    fails.append(f"{wf}: {run}: the live wait reads {ev(w[0]['with']['url'], c)}, not pkg.0cs.lan")
                v = jobs["verify"]
                if not truthy(ev(v["if"], c)):
                    fails.append(f"{wf}: {run}: no install check after the live wait")
                add = [s for s in v["steps"] if "add-openmixer@" in str(s.get("uses", ""))][0]
                if ev(add["with"]["base-url"], c) != "https://pkg.0cs.lan":
                    fails.append(f"{wf}: {run}: the install check reads {ev(add['with']['base-url'], c)}")
            b = truthy(ev(bump["if"], c))
            if b != (run == "a pull request into devel" and target != ""):
                fails.append(f"{wf}: {run} (target {target or 'none'}): the Pages bump check runs={b}")
# the release preflight, as written, on a tag release with no target: exits 0 before any Pages read
act = yaml.safe_load(open(sys.argv[3]))
run = [s for s in act["runs"]["steps"] if s.get("id") == "check"][0]["run"]
with tempfile.TemporaryDirectory() as d:
    open(f"{d}/out", "w").close()
    bin_ = f"{d}/bin"; __import__("os").mkdir(bin_)
    open(f"{bin_}/curl", "w").write("#!/bin/sh\necho CURL-CALLED >&2\nexit 7\n"); __import__("os").chmod(f"{bin_}/curl", 0o755)
    env = {"PATH": f"{bin_}:/usr/bin:/bin", "GITHUB_OUTPUT": f"{d}/out", "GITHUB_ACTION_PATH": d, "PUBLISH": "true", "TARGET": "",
           "GPG_KEY": "", "PAGES_TOKEN": "", "REF": "refs/tags/v1.2.0", "REF_TYPE": "tag", "REQUIRE_TAG": "true", "TAG": "v1.2.0",
           "PACKAGES": "omx-a", "REPUBLISH": "false", "KIND": "rpm", "RELEASES": "45", "CATCH_UP": "false", "DEVEL_VERSION": "",
           "STAGED_VERSION": "", "LEVEL": "", "NAME": "omx-a", "EXEMPT": "", "BEFORE": "", "CALLER": ""}
    p = subprocess.run(["bash", "-c", run], env=env, capture_output=True, text=True)
    if p.returncode != 0 or "CURL-CALLED" in p.stderr or "no Pages target" not in p.stdout:
        fails.append(f"release-preflight: a tag release with no target exited {p.returncode}: {p.stdout.strip()} {p.stderr.strip()}")
if fails:
    print("\n".join("FAIL: " + f for f in fails)); sys.exit(1)
print("ok   build-rpm.yml and build-deb.yml: no Pages route by default; the live wait and the install check read pkg.0cs.lan")
PY
}
check "$root"
bash "$root/.github/actions/channel-live/wait.sh" --self-test
# sabotage: each one must turn the check red
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
sab() { # <name> <file> <python replace from> <to>
  rm -rf "$t/r"; mkdir -p "$t/r"; cp -a "$root/.github" "$t/r/"
  python3 -I -c 'import sys; p,a,b=sys.argv[1:4]; s=open(p).read(); assert a in s, a; open(p,"w").write(s.replace(a,b,1))' "$t/r/$2" "$3" "$4"
  if check "$t/r" >/dev/null 2>&1; then echo "FAIL sabotage: $1 stays green"; exit 1; else echo "ok   sabotage: $1 is red"; fi
}
sab "the Pages target as the default" .github/workflows/build-rpm.yml "        default: ''
        description: 'The Pages repository" "        default: 'Open-Mixer/open-mixer.github.io'
        description: 'The Pages repository"
sab "the Pages bump check with no target" .github/workflows/build-deb.yml "github.base_ref == 'devel') && inputs.target-repo != ''" "github.base_ref == 'devel')"
sab "pages-live back in the live job" .github/workflows/build-rpm.yml "actions/channel-live@openmixer-v1" "actions/pages-live@openmixer-v1"
sab "a live wait on a pull request" .github/workflows/build-deb.yml "|| inputs.staged) && (inputs.target-repo == ''" "|| inputs.staged || startsWith(github.event_name, 'pull_request')) && (inputs.target-repo == ''"
# shellcheck disable=SC2016 # the step's own text, matched literally
sab "a release preflight that reads Pages with no target" .github/actions/release-preflight/action.yml '        if [ -z "$TARGET" ]; then' '        if false; then'
