#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The promotion of a staged version to the channel (promote-staged.yml, docs/release-operations.md), offline. Proves:
#   - collect.py, on a stub channel: one staged build is found by its version and commit, with its subpackages and its
#     source package, in every release and architecture, and its checksums name the paths of the channel root;
#   - it refuses, and copies nothing, a staged tree that lacks a distribution directory the matrix has, a release
#     with no source package, a version staging does not hold, two staged commits with none named, and a release the
#     channel root serves the package for and the promotion does not cover, unless release-matrix/frozen.txt lists that
#     kind and release (served, no longer built: left as it is);
#   - the workflow, rendered: nothing in it builds; a run that is not a tag push signs and pushes nothing and creates
#     no release; a tag push publishes with staging off, in the live publish group, and creates the release only after
#     the channel serves the bytes staging served and the install checks passed; no job creates the tag.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
collect=$here/.github/actions/promote-staged/collect.py
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail() { echo "FAIL: $*"; exit 1; }
ok() { echo "ok   $*"; }

# a stub channel: omx-lib 3.14.0 staged twice (two commits), the real tree serving 3.13.0. T is the commit time part of
# the staged names (git<commit time>.<sha>); empty gives the names staged before it was there, still found by their sha
mk() { mkdir -p "$(dirname "$1")"; echo "$1" > "$1"; }
T=
channel() { # <dir>
    local c=$1 rel a suite sha
    for sha in 5f455d3 0badc0d; do
        for rel in 44 45; do
            mk "$c/staging/rpm/fedora/$rel/SRPMS/omx-lib-3.14.0-1.git$T$sha.fc$rel.src.rpm"
            mk "$c/staging/rpm/fedora/$rel/noarch/omx-lib-data-3.14.0-1.git$T$sha.fc$rel.noarch.rpm"
            for a in x86_64 aarch64; do
                mk "$c/staging/rpm/fedora/$rel/$a/omx-lib-3.14.0-1.git$T$sha.fc$rel.$a.rpm"
                mk "$c/staging/rpm/fedora/$rel/$a/omx-lib-devel-3.14.0-1.git$T$sha.fc$rel.$a.rpm"
            done
        done
        for suite in bookworm trixie; do
            mk "$c/staging/deb/debian/$suite/all/omx-lib-data_3.14.0+git$T${sha}_all.deb"
            for a in amd64 arm64; do
                mk "$c/staging/deb/debian/$suite/$a/libomx-lib0_3.14.0+git$T${sha}_$a.deb"
                mk "$c/staging/deb/debian/$suite/$a/libomx-lib-dev_3.14.0+git$T${sha}_$a.deb"
            done
        done
    done
    # another package and another version of this one, staged beside it
    mk "$c/staging/rpm/fedora/44/x86_64/omx-other-3.14.0-1.git1234567.fc44.x86_64.rpm"
    mk "$c/staging/rpm/fedora/44/x86_64/omx-lib-3.14.1-1.git7654321.fc44.x86_64.rpm"
    mk "$c/staging/deb/debian/trixie/amd64/libomx-other0_3.14.0+git1234567_amd64.deb"
    for rel in 44 45; do mk "$c/rpm/fedora/$rel/x86_64/omx-lib-3.13.0-1.fc$rel.x86_64.rpm"; done
    mk "$c/deb/debian/trixie/amd64/libomx-lib0_3.13.0_amd64.deb"
}
rpm_args=(rpm --name omx-lib --version 3.14.0 --binaries "omx-lib omx-lib-data" --releases "44 45" --arches "x86_64 aarch64")
deb_args=(deb --name omx-lib --version 3.14.0 --binaries "libomx-lib0 omx-lib-data" --releases "bookworm trixie" --arches "amd64 arm64")
refuses() { # <what> <pattern> <collect args>...
    local what=$1 pat=$2; shift 2
    rm -rf "$t/out" "$t/out.sha256"
    if python3 -I "$collect" "$@" --out "$t/out" > "$t/log" 2>&1; then fail "$what: accepted"; fi
    grep -qE "$pat" "$t/log" || fail "$what: refused without naming it: $(cat "$t/log")"
    [ ! -e "$t/out" ] || fail "$what: refused, and files were copied"
    ok "refused: $what"
}

channel "$t/c"
# ---- one staged build, found whole
python3 -I "$collect" "$t/c" "${rpm_args[@]}" --commit 5f455d3 --out "$t/rpm" > "$t/log" || fail "the rpm collect failed: $(cat "$t/log")"
[ "$(find "$t/rpm" -name '*.rpm' | wc -l)" = 12 ] || fail "rpm: $(find "$t/rpm" -name '*.rpm' | wc -l) files, not the 12 of the commit"
! find "$t/rpm" -name '*0badc0d*' -o -name 'omx-other*' -o -name '*3.14.1*' | grep -q . || fail "rpm: a file of another commit, package or version went along"
[ "$(tail -1 "$t/log")" = "commit 5f455d3" ] || fail "rpm: the commit is not the last line"
grep -q "  rpm/fedora/45/aarch64/omx-lib-devel-3.14.0-1.git5f455d3.fc45.aarch64.rpm$" "$t/rpm.sha256" || fail "rpm: the checksums do not name the channel root"
(cd "$t/c/staging" && sha256sum -c --quiet "$t/rpm.sha256") || fail "rpm: a checksum is not that of the staged file"
ok "rpm: the 12 files of one commit, with checksums by their path in the channel root"
python3 -I "$collect" "$t/c" "${deb_args[@]}" --commit 5f455d3c0ffee --out "$t/deb" > "$t/log" || fail "the deb collect failed: $(cat "$t/log")"
[ "$(find "$t/deb" -name '*.deb' | wc -l)" = 10 ] || fail "deb: $(find "$t/deb" -name '*.deb' | wc -l) files, not the 10 of the commit"
[ -f "$t/deb/bookworm/omx-lib-data_3.14.0+git5f455d3_all.deb" ] && [ -f "$t/deb/trixie/libomx-lib-dev_3.14.0+git5f455d3_arm64.deb" ] ||
    fail "deb: not laid out <suite>/<file>"
ok "deb: the 10 files of one commit, laid out by suite; a full commit names its short one"

# ---- the same with the commit time before the sha, rpm and deb
T=1794480000. channel "$t/n"
python3 -I "$collect" "$t/n" "${rpm_args[@]}" --commit 5f455d3 --out "$t/nrpm" > "$t/log" || fail "the rpm collect of the names with a commit time failed: $(cat "$t/log")"
[ "$(find "$t/nrpm" -name '*.git1794480000.5f455d3.*' | wc -l)" = 12 ] || fail "rpm: not the 12 files of the commit under the names with a commit time"
python3 -I "$collect" "$t/n" "${deb_args[@]}" --commit 5f455d3 --out "$t/ndeb" > "$t/log" || fail "the deb collect of the names with a commit time failed: $(cat "$t/log")"
[ "$(find "$t/ndeb" -name '*+git1794480000.5f455d3_*' | wc -l)" = "$(find "$t/n/staging/deb" -name '*+git1794480000.5f455d3_*' | wc -l)" ] || fail "deb: not every file of the commit under the names with a commit time"
refuses "two staged commits with a commit time, none named" 'of 2 commits \(0badc0d 5f455d3\)' "$t/n" "${rpm_args[@]}"
ok "the staged names with a commit time before the sha are found by their sha"
# ---- the refusals
refuses "two staged commits, none named" 'of 2 commits \(0badc0d 5f455d3\)' "$t/c" "${rpm_args[@]}"
refuses "a version staging does not hold" 'holds no omx-lib 3.15.0' "$t/c" rpm --name omx-lib --version 3.15.0 --releases 44 --arches x86_64
refuses "a commit staging does not hold" 'holds no omx-lib 3.14.0 of commit abcdef0' "$t/c" "${rpm_args[@]}" --commit abcdef0
# a TESTED cell (quick.txt: fc45 x86_64, trixie arm64) staging lacks is refused; any other is listed missing, to be built
channel "$t/d"; rm -rf "$t/d/staging/rpm/fedora/45/x86_64" "$t/d/staging/deb/debian/trixie/arm64"
refuses "rpm: a tested cell staging lacks" 'staging/rpm/fedora/45/x86_64 holds no omx-lib 3.14.0 of 5f455d3' "$t/d" "${rpm_args[@]}" --commit 5f455d3
refuses "deb: a tested cell staging lacks" 'staging/deb/debian/trixie/arm64 holds no libomx-lib0 3.14.0 of 5f455d3' "$t/d" "${deb_args[@]}" --commit 5f455d3
# the staged run of the ruling: the tested cells alone; every other cell is missing, nothing refused
qs() { # <dir>: a channel whose staging holds the tested cells alone, the root serving 3.13.0
    channel "$1"
    rm -rf "$1"/rpm/fedora/44 "$1"/staging/rpm/fedora/44 "$1/staging/rpm/fedora/45/aarch64" "$1"/staging/deb/debian/bookworm "$1/staging/deb/debian/trixie/amd64"
}
q_rpm=(rpm --name omx-lib --version 3.14.0 --binaries "omx-lib omx-lib-data" --releases 45 --arches "x86_64 aarch64")
q_deb=(deb --name omx-lib --version 3.14.0 --binaries "libomx-lib0 omx-lib-data" --releases trixie --arches "amd64 arm64")
qs "$t/q"
python3 -I "$collect" "$t/q" "${q_rpm[@]}" --commit 5f455d3 --out "$t/qrpm" > "$t/log" 2>&1 || fail "rpm: the tested cells alone are refused: $(cat "$t/log")"
[ "$(cat "$t/qrpm.missing")" = "45 aarch64" ] || fail "rpm: missing is '$(cat "$t/qrpm.missing")', not 45 aarch64"
grep -qx 'missing 45 aarch64' "$t/log" || fail "rpm: the run does not say which cell is missing"
! find "$t/qrpm" -name '*aarch64*' | grep -q . || fail "rpm: a file of the missing cell went along"
python3 -I "$collect" "$t/q" "${q_deb[@]}" --commit 5f455d3 --out "$t/qdeb" > "$t/log" || fail "deb: the tested cells alone are refused: $(cat "$t/log")"
[ "$(cat "$t/qdeb.missing")" = "trixie amd64" ] || fail "deb: missing is '$(cat "$t/qdeb.missing")', not trixie amd64"
ok "a staging of the tested cells alone: kept, and the other cells listed missing (45 aarch64, trixie amd64)"
# a re-run after the missing cell was published: the root serves it for this commit, so nothing is missing
mk "$t/q/rpm/fedora/45/aarch64/omx-lib-3.14.0-1.git5f455d3.fc45.aarch64.rpm"
python3 -I "$collect" "$t/q" "${q_rpm[@]}" --commit 5f455d3 --out "$t/qrpm2" > "$t/log" || fail "rpm: the re-run failed: $(cat "$t/log")"
[ ! -s "$t/qrpm2.missing" ] || fail "rpm: a cell the root serves for this commit is missing again: $(cat "$t/qrpm2.missing")"
# served for ANOTHER commit is still missing
qs "$t/q2"; mk "$t/q2/rpm/fedora/45/aarch64/omx-lib-3.14.0-1.git0badc0d.fc45.aarch64.rpm"
python3 -I "$collect" "$t/q2" "${q_rpm[@]}" --commit 5f455d3 --out "$t/qrpm3" > "$t/log" || fail "rpm: $(cat "$t/log")"
[ "$(cat "$t/qrpm3.missing")" = "45 aarch64" ] || fail "rpm: a cell the root serves for another commit is not missing"
ok "a re-run: a cell the root serves for this commit is done; one it serves for another commit is still missing"
channel "$t/e"; rm "$t/e/staging/rpm/fedora/45/SRPMS/omx-lib-3.14.0-1.git5f455d3.fc45.src.rpm" "$t/e/staging/deb/debian/trixie/all/omx-lib-data_3.14.0+git5f455d3_all.deb"
refuses "rpm: a tested release with no source package" 'fedora/45/SRPMS holds no source package' "$t/e" "${rpm_args[@]}" --commit 5f455d3
refuses "deb: an all package missing from one suite" 'debian/trixie/arm64 holds no omx-lib-data' "$t/e" "${deb_args[@]}" --commit 5f455d3
channel "$t/f"; mk "$t/f/rpm/fedora/43/x86_64/omx-lib-3.12.0-1.fc43.x86_64.rpm"; mk "$t/f/deb/debian/forky/amd64/libomx-lib0_3.12.0_amd64.deb"
refuses "rpm: a release the channel serves and the promotion lacks" 'serves omx-lib in rpm/fedora/43' "$t/f" "${rpm_args[@]}" --commit 5f455d3
refuses "deb: a suite the channel serves and the promotion lacks" 'serves libomx-lib0 in deb/debian/forky' "$t/f" "${deb_args[@]}" --commit 5f455d3
# a FROZEN release (release-matrix/frozen.txt: the channel still serves it, nothing builds it any more; owner ruling
# 2026-11-19 for fc44) is not held against the promotion's matrix: its tree stays as it is, the promotion covers the
# built releases. Only the listed kind and release are excused: the same release of the other kind, and any other
# release, are still refused. PROMOTE_FROZEN names the list (the test's seam; the default is the one beside quick.txt).
printf '# kind release\nrpm 43\n' > "$t/frozen.txt"
rm -rf "$t/out" "$t/out.sha256"
PROMOTE_FROZEN="$t/frozen.txt" python3 -I "$collect" "$t/f" "${rpm_args[@]}" --commit 5f455d3 --out "$t/out" > "$t/log" 2>&1 ||
    fail "rpm: a frozen release the channel serves still refuses the promotion: $(cat "$t/log")"
[ "$(find "$t/out" -name '*.rpm' | wc -l)" = 12 ] || fail "rpm: the promotion past a frozen release is not the 12 files of the commit"
! find "$t/out" -name '*fc43*' | grep -q . || fail "rpm: a file of the frozen release went along"
ok "rpm: a frozen release the channel serves is left as it is, the promotion covers the built releases"
PROMOTE_FROZEN="$t/frozen.txt" refuses "deb: a suite not listed frozen (the rpm line excuses no deb suite)" 'serves libomx-lib0 in deb/debian/forky' "$t/f" "${deb_args[@]}" --commit 5f455d3
mk "$t/f/rpm/fedora/42/x86_64/omx-lib-3.11.0-1.fc42.x86_64.rpm"
PROMOTE_FROZEN="$t/frozen.txt" refuses "rpm: a served release beside a frozen one, not listed" 'serves omx-lib in rpm/fedora/42' "$t/f" "${rpm_args[@]}" --commit 5f455d3
printf 'rpm\n' > "$t/bad.txt"
PROMOTE_FROZEN="$t/bad.txt" refuses "a frozen list line that is not <kind> <release>" 'frozen\.txt|not .<kind> <release>.' "$t/f" "${rpm_args[@]}" --commit 5f455d3
grep -v '^#' "$here/.github/actions/release-matrix/frozen.txt" | grep -qx 'rpm 44' || fail "release-matrix/frozen.txt does not list rpm 44 (owner ruling 2026-11-19)"
ok "release-matrix/frozen.txt lists rpm 44"
! grep -v '^#' "$here/.github/actions/release-matrix/frozen.txt" | grep -q '^deb ' || fail "release-matrix/frozen.txt lists a Debian release: Debian is trixie only, a retired release is removed, not frozen (owner ruling 2026-11-28)"
ok "release-matrix/frozen.txt lists no Debian release"

# ---- the workflow, rendered
wf=$here/.github/workflows/promote-staged.yml
cat > "$t/wf.py" <<'PY'
import re, sys, yaml
d = yaml.safe_load(open(sys.argv[1])); jobs = d["jobs"]
TAG = "(github.event_name == 'push' && startsWith(github.ref, 'refs/tags/'))"
# no line wrapping: a wrapped dump splits a phrase the asserts below search for
text = lambda j: yaml.safe_dump(jobs[j], width=10**9)
def uses(j, what): return [s for s in jobs[j]["steps"] if f"/{what}@" in s.get("uses", "")]
for j in jobs:
    assert not re.search(r"rpmbuild|dpkg-buildpackage|debuild|\bmock\b|workflows/build-(rpm|deb)\.yml|actions/(rpm|deb)-deps@|rpmsign|--addsign", text(j)), \
        f"job {j} builds or signs a package"
for j, pub in (("rpm", "publish-rpms"), ("deb", "publish-debs")):
    steps = jobs[j]["steps"]
    names = [s.get("uses", "").split("/")[-1].split("@")[0] for s in steps]
    assert "promote-staged" in names and pub in names and names.index("promote-staged") < names.index(pub), f"job {j}: the publish is not after the collect"
    c = uses(j, "promote-staged")[0]["with"]
    assert c.get("vouch", "true") == "true", f"job {j} publishes without the signature check"
    assert c["commit"] == "${{ needs.find.outputs.short }}", f"job {j} does not promote the commit the find job checked"
    w = uses(j, pub)[0]["with"]
    assert w["staging"] is False, f"job {j} publishes to staging"
    assert w["sign"] == "true" and jobs[j]["if"] == "${{ " + TAG[1:-1] + " }}", f"job {j}: not sign true under the tag condition alone"
    assert w[f"{j}-dir"] == c["out"], f"job {j} publishes another directory than the collected one"
    assert jobs[j]["concurrency"] == {"group": "publish-${{ inputs.target-repo }}-live",
                                      "cancel-in-progress": False}, f"job {j} is not in the publish group of the channel"
    dj = jobs[j + "-dry-run"]
    dw = uses(j + "-dry-run", pub)[0]["with"]
    assert dw["sign"] == "false" and "!" + TAG in dj["if"] and "concurrency" not in dj, f"job {j}-dry-run signs or pushes, or shares the live group"
    after = steps[names.index(pub) + 1]
    assert "sha256sum -c" in after.get("run", ""), f"job {j} does not compare the tree with the staged checksums right after the publish"
need = lambda j: set(jobs[j]["needs"] if isinstance(jobs[j]["needs"], list) else [jobs[j]["needs"]])
assert {"rpm", "deb"} <= need("served") and TAG in jobs["served"]["if"], "the served check does not follow both publishes, or runs on a dry run"
for j in ("verify-rpm", "verify-deb"):
    assert "served" in need(j) and "needs.served.result == 'success'" in jobs[j]["if"], f"{j} runs without the served bytes"
    assert all("staging" not in (s.get("with") or {}) for s in uses(j, "add-openmixer")), f"{j} adds the staging channel"
r = jobs["release-go"]
assert jobs["release"]["if"] == "${{ " + TAG[1:-1] + " }}" and "release-go" in need("release"), "the release job is not the tag condition alone behind its gate"
assert {"served", "verify-rpm", "verify-deb"} <= need("release-go"), "the tag does not wait for the served bytes and the install checks"
want = ["!cancelled()", TAG, "needs.served.result == 'success'",
        "(needs.verify-rpm.result == 'success' || needs.verify-rpm.result == 'skipped')",
        "(needs.verify-deb.result == 'success' || needs.verify-deb.result == 'skipped')"]
got = [c.strip().replace("TAGCOND", TAG) for c in re.sub(r"^\$\{\{|\}\}$", "", r["if"].strip().replace(TAG, "TAGCOND")).split("&&")]
assert sorted(got) == sorted(want), f"the release job runs on another condition than the five this test knows: {r['if']}"
for j in jobs:
    writes = (jobs[j].get("permissions") or {}).get("contents") == "write"
    assert writes == (j == "release"), f"job {j}: contents write is for the release job alone"
    assert not re.search(r"git/refs|git (tag|push)", text(j)), f"job {j} creates a tag: the tag push is the trigger, never an output"
    if j != "release":
        assert not re.search(r"gh release (create|upload)", text(j)), f"job {j} releases"
assert d["permissions"] == {"contents": "read"}
find = text("find")
assert "merge-base --is-ancestor" in find and "secrets." not in find, "the find job does not check the commit, or reads a secret"
PY
python3 -I "$t/wf.py" "$wf" || fail "the workflow is not the promotion its header describes"
ok "workflow: nothing builds or signs a package; a run that is not a tag push pushes and releases nothing and no job creates the tag; the release waits for the served bytes and the install checks"
# ---- the dry-run path: the `ver` step reads the INPUTS (a step cannot read its own outputs), and the three cases run
cat > "$t/ver.py" <<'PY'
import os, subprocess, sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
st = [x for x in d["jobs"]["find"]["steps"] if x.get("id") == "ver"][0]
assert st["env"]["IN_VERSION"] == "${{ inputs.version }}" and st["env"]["IN_COMMIT"] == "${{ inputs.commit }}", \
    f"the ver step reads {st['env']['IN_VERSION']!r} / {st['env']['IN_COMMIT']!r}, not the version and commit inputs"
def run(tagged, ref, ver, commit):
    out = os.path.join(sys.argv[2], "out"); open(out, "w").close()
    env = dict(PATH=os.environ["PATH"], TAGGED=tagged, REF_NAME=ref, IN_VERSION=ver, IN_COMMIT=commit, GITHUB_OUTPUT=out, GITHUB_SHA="abc1234")
    r = subprocess.run(["bash", "-c", st["run"]], env=env, capture_output=True, text=True)
    return r.returncode, open(out).read().split()
assert run("false", "main", "3.14.0", "5f455d3") == (0, ["version=3.14.0", "commit=5f455d3"]), "a dry run does not take the inputs"
assert run("false", "main", "", "")[0] != 0, "a dry run with no version is not refused"
assert run("true", "v3.14.0", "", "") == (0, ["version=3.14.0", "commit=abc1234"]), "a tag push does not take the tag and its commit"
assert run("true", "v3.14.0", "3.15.0", "")[0] != 0, "a version input that is not the tag is not refused"
assert run("true", "nightly", "", "")[0] != 0, "a tag that is not v<version> is not refused"
PY
mkdir -p "$t/verout"
python3 -I "$t/ver.py" "$wf" "$t/verout" || fail "the dry-run path of the find job is broken"
ok "find job: a dry run takes version and commit from the inputs, a tag push from the tag and its commit; a mismatch or a bad tag is refused"
sed 's/IN_VERSION: ${{ inputs.version }}/IN_VERSION: ${{ steps.ver.outputs.version }}/' "$wf" > "$t/sabv.yml"
! cmp -s "$wf" "$t/sabv.yml" || fail "sabotage: ver step read changed nothing"
if python3 -I "$t/ver.py" "$t/sabv.yml" "$t/verout" >/dev/null 2>&1; then fail "sabotage: a ver step reading its own outputs passes"; fi
ok "sabotage: a ver step that reads its own outputs is red"
sab() { # <what> <sed expression>
    sed "$2" "$wf" > "$t/sab.yml"
    ! cmp -s "$wf" "$t/sab.yml" || fail "sabotage: $1 changed nothing"
    if python3 -I "$t/wf.py" "$t/sab.yml" >/dev/null 2>&1; then fail "sabotage: $1 passes"; fi
    ok "sabotage: $1 is red"
}
sab "a release job that runs on a dispatch" '/^  release-go:/,/^  release:/ s/ \&\& (github.event_name == .push. \&\& startsWith(github.ref, .refs\/tags\/.))//'
sab "a release job whose condition is not the tag alone" '/^  release:/,$ s/^    if: .*/    if: ${{ always() }}/'
sab "a dispatch-triggered promote (a publish that signs on any event)" 's/sign: .true./sign: ${{ inputs.rpm }}/'
sab "a publish to staging" 's/staging: false/staging: true/'
sab "a tag that does not wait for the install checks" 's/needs: \[find, served, verify-rpm, verify-deb\]/needs: [find, served]/'
sab "a publish without the signature check" "s/^          out: promote\/rpm$/&\n          vouch: 'false'/"
sab "a release job that creates the tag" 's/^      - uses: Open-Mixer\/.github\/.github\/actions\/changelog@openmixer-v1$/      - run: gh api repos\/x\/git\/refs -f ref=refs\/tags\/v1\n&/'
sab "a publish outside the channel's group" "s/target-repo }}-live/target-repo }}-other/"
sab "a find job that skips the default branch check" '/merge-base --is-ancestor/d'
# 2026-11-29 (owner): main is the default branch and a merge to devel is what stages a build: the commit step promotes a
# commit on devel that main does not hold yet, and still refuses one on neither (a lane commit that never landed)
g() { git -C "$t/landed" -c user.name=t -c user.email=t@t -c commit.gpgsign=false "$@"; }
git init -q -b main "$t/landed"; g commit -q --allow-empty -m base; g update-ref refs/remotes/origin/main HEAD
g checkout -q -b devel; g commit -q --allow-empty -m on-devel; dev=$(g rev-parse --short=7 HEAD); g update-ref refs/remotes/origin/devel HEAD
g checkout -q -b lane/x; g commit -q --allow-empty -m on-a-lane; lane=$(g rev-parse --short=7 HEAD)
python3 -I - "$wf" > "$t/commit-step.sh" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
print([x for x in d["jobs"]["find"]["steps"] if x.get("id") == "commit"][0]["run"])
PY
cstep() { (cd "$t/landed" && : > "$t/cout" && env -i PATH="$PATH" HOME="$t" RPM_COMMIT="$1" DEB_COMMIT="$1" VERSION=9.9.9 DEFAULT_BRANCH=main GITHUB_REPOSITORY=o/r GITHUB_OUTPUT="$t/cout" bash -e "$t/commit-step.sh"); }
cstep "$dev" > "$t/c.out" 2>&1 || fail "a staged build of a devel commit, main the default, is refused: $(cat "$t/c.out")"
grep -q "^commit=$(g rev-parse "$dev")$" "$t/cout" || fail "the devel commit is not the promoted commit"
if cstep "$lane" > "$t/c.out" 2>&1; then fail "a staged build of a commit on no landed branch is promoted"; fi
grep -q 'is on neither main nor devel' "$t/c.out" || fail "the refusal does not name both branches: $(cat "$t/c.out")"
ok "commit step: a devel commit is promoted though main is the default; a commit on neither is refused by name"
echo "promote-staged: all passed"
