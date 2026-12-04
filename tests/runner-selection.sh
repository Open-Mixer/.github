#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Runner selection of the package builds: a real release (a tag push or a release event) of a PUBLIC repository
# builds its x86 jobs on GitHub-hosted ubuntu-latest, so a release never queues behind pull-request CI on the
# self-hosted pool; a pull request or a branch push keeps the caller's runner; a PRIVATE repository always keeps its own
# runner, so nothing private runs on a GitHub-hosted runner. aarch64/arm64 keeps ubuntu-24.04-arm in the workflows that
# take no arm runner; build-rpm and build-deb take the caller's arm-runner (arc-openmixer-arm64, the cluster's arm64
# scale set that reaches pkg.0cs.lan, owner 2026-12-04) under the same rules, ubuntu-24.04-arm on a public release.
# The check evaluates every runs-on expression of the matrix and single-runner jobs for each case.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
fail=0
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
cat > "$t/eval.py" <<'PY'
import re, sys, yaml

class C(dict):
    def __getattr__(self, k): return self.get(k)

def build(case):
    ev, ref, private, fork, arch = case
    pr = C(head=C(repo=C(full_name="x/y" if fork else "o/r", fork=fork)))
    event = C(repository=C(private=private), pull_request=pr)
    return dict(github=C(event_name=ev, ref=ref, repository="o/r", event=event),
                inputs=C(runner="arc-freemixer", **{"arm-runner": "arc-openmixer-arm64"}), vars=C(OMX_RUNNER="arc-freemixer"), matrix=C(arch=arch))

def evaluate(expr, env):
    e = expr.strip()
    assert e.startswith("${{") and e.endswith("}}"), expr
    e = e[3:-2]
    e = e.replace("inputs.arm-runner", "inputs.get('arm-runner')")
    e = re.sub(r"startsWith\(([^,]+),\s*([^)]+)\)", r"(\1).startswith(\2)", e)
    e = e.replace("||", " or ").replace("&&", " and ").replace("!=", " != ")
    e = e.replace("false", "False").replace("true", "True")
    for k in ("github", "inputs", "vars", "matrix"):
        e = re.sub(rf"\b{k}\.", f"{k}.", e)
    return eval(e, {"__builtins__": {}}, env)

f, ev, ref, private, fork, arch, want = sys.argv[1:8]
case = (ev, ref, private == "private", fork == "fork", arch)
d = yaml.safe_load(open(f))
n = 0
for name, job in d["jobs"].items():
    ro = str(job.get("runs-on", ""))
    if "inputs.runner" not in ro and "vars.OMX_RUNNER" not in ro:
        continue
    a = arch
    if arch == "ARM":
        m = re.search(r"matrix\.arch == '(aarch64|arm64)'", ro)
        if not m:
            continue
        a = m.group(1)
    got = evaluate(ro, build(case[:4] + (a,)))
    n += 1
    assert got == want, f"{f}: job {name} ({ev} {ref} {private} {fork} {arch}) -> {got!r}, want {want!r}"
assert n or arch == "ARM", f"{f}: no caller-chosen runs-on found"
PY
cases() { # name event ref visibility fork arch want
  cat <<'C'
public-tag push refs/tags/v1.2.3 public nofork x86 ubuntu-latest
public-release release refs/tags/v1.2.3 public nofork x86 ubuntu-latest
public-tag-arm push refs/tags/v1.2.3 public nofork ARM ubuntu-24.04-arm
public-pr pull_request refs/pull/5/merge public nofork x86 arc-freemixer
public-branch push refs/heads/main public nofork x86 arc-freemixer
public-fork-pr pull_request refs/pull/5/merge public fork x86 ubuntu-latest
private-tag push refs/tags/v1.2.3 private nofork x86 arc-freemixer
private-release release refs/tags/v1.2.3 private nofork x86 arc-freemixer
private-pr pull_request refs/pull/5/merge private nofork x86 arc-freemixer
C
}
run() { # file
  local f=$1 n ev ref vis fork arch want a
  while read -r n ev ref vis fork arch want; do
    a=$arch; [ "$a" = x86 ] && a=x86_64
    python3 -I "$t/eval.py" "$f" "$ev" "$ref" "$vis" "$fork" "$a" "$want" >"$t/out" 2>&1 \
      || { echo "FAIL $(basename "$f") $n: $(tail -1 "$t/out")"; return 1; }
    echo "ok   $(basename "$f") $n"
  done < <(cases)
}
# the arm cells of the package builds: the caller's arm runner, hosted on a public release and a fork's pull request
arm_cases() {
  cat <<'C'
public-tag-arm push refs/tags/v1.2.3 public nofork ARM ubuntu-24.04-arm
public-release-arm release refs/tags/v1.2.3 public nofork ARM ubuntu-24.04-arm
public-pr-arm pull_request refs/pull/5/merge public nofork ARM arc-openmixer-arm64
public-branch-arm push refs/heads/devel public nofork ARM arc-openmixer-arm64
public-fork-pr-arm pull_request refs/pull/5/merge public fork ARM ubuntu-24.04-arm
private-tag-arm push refs/tags/v1.2.3 private nofork ARM arc-openmixer-arm64
private-pr-arm pull_request refs/pull/5/merge private nofork ARM arc-openmixer-arm64
C
}
run_arm() { # file: every arm job reads the caller's arm runner
  local f=$1 n ev ref vis fork arch want
  grep -q "inputs.arm-runner" "$f" || { echo "FAIL $(basename "$f"): no arm job reads inputs.arm-runner"; return 1; }
  while read -r n ev ref vis fork arch want; do
    python3 -I "$t/eval.py" "$f" "$ev" "$ref" "$vis" "$fork" "$arch" "$want" >"$t/out" 2>&1 \
      || { echo "FAIL $(basename "$f") $n: $(tail -1 "$t/out")"; return 1; }
    echo "ok   $(basename "$f") $n"
  done < <(arm_cases)
}
for w in build-rpm build-deb; do
  run_arm "$here/.github/workflows/$w.yml" || fail=1
done
# sabotage: an arm job back on the fixed hosted label ignores the caller's arm runner and is red
sed "s/matrix.arch == 'aarch64' \&\& (.*inputs.arm-runner || 'ubuntu-24.04-arm') ||/matrix.arch == 'aarch64' \&\& 'ubuntu-24.04-arm' ||/" \
  "$here/.github/workflows/build-rpm.yml" > "$t/build-rpm-arm.yml"
cmp -s "$here/.github/workflows/build-rpm.yml" "$t/build-rpm-arm.yml" && { echo "FAIL sabotage: build-rpm.yml has no arm clause to break"; fail=1; }
if run_arm "$t/build-rpm-arm.yml" >/dev/null 2>&1; then echo "FAIL sabotage: a fixed hosted arm runner passes"; fail=1
else echo "ok   sabotage: a fixed hosted arm runner is red"; fi
# sabotage: an arm clause without its release rule sends a public release to the cluster and is red
sed "s/'ubuntu-24.04-arm' || (startsWith(github.ref, 'refs\/tags\/') || github.event_name == 'release') \&\& github.event.repository.private == false \&\& 'ubuntu-24.04-arm' || inputs.arm-runner/'ubuntu-24.04-arm' || inputs.arm-runner/" \
  "$here/.github/workflows/build-deb.yml" > "$t/build-deb-arm.yml"
cmp -s "$here/.github/workflows/build-deb.yml" "$t/build-deb-arm.yml" && { echo "FAIL sabotage: build-deb.yml has no arm release rule to break"; fail=1; }
if run_arm "$t/build-deb-arm.yml" >/dev/null 2>&1; then echo "FAIL sabotage: a public arm release on the cluster passes"; fail=1
else echo "ok   sabotage: a public arm release on the cluster is red"; fi
# an ARM case only reads the arm jobs; the x86_64 jobs of the same file are covered by the other cases
for w in build-rpm build-deb surge-xt-rpm surge-xt-deb pugl-nanovg-rpm pugl-nanovg-deb mod-host-protocol-rpm \
         mod-host-protocol-deb clap-headers-deb; do
  run "$here/.github/workflows/$w.yml" || fail=1
done
# sabotage: with the release clause taken out, a public tag no longer reaches ubuntu-latest and the check goes red
sed "s/(startsWith(github.ref, 'refs\/tags\/') || github.event_name == 'release') \&\& github.event.repository.private == false \&\& 'ubuntu-latest' || //" \
  "$here/.github/workflows/build-rpm.yml" > "$t/build-rpm.yml"
if run "$t/build-rpm.yml" >/dev/null 2>&1; then echo "FAIL sabotage: no release clause passes"; fail=1
else echo "ok   sabotage: no release clause is red"; fi
# sabotage: a release clause that ignores the repository's visibility sends a private tag to a hosted runner
sed "s/ \&\& github.event.repository.private == false//" "$here/.github/workflows/build-rpm.yml" > "$t/build-rpm.yml"
if run "$t/build-rpm.yml" >/dev/null 2>&1; then echo "FAIL sabotage: private tag on hosted passes"; fail=1
else echo "ok   sabotage: a private tag on a hosted runner is red"; fi
exit "$fail"
