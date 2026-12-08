#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# release-preflight refuses a release of a version the channel already serves, naming the file: the step is read out
# of the action file and run against a stub curl that answers the repository and its tree. Arms: a new version passes;
# the same rpm version, the same deb version (with and without a revision) and a glob name are refused with the file
# named; another package at that version passes; republish lets it through; a dry run and a branch run never ask;
# a deb release passes over the rpms of its own version (its rpm job published them) and refuses its own debs, and the
# same the other way round. Per release: an rpm release for fc45 passes over the same version served for fc44 only and
# is refused once fc45 holds it, a release for fc44 and fc45 is refused by the fc44 file, a deb release for bookworm
# passes over the trixie deb and one for trixie is refused; and with the per-release filter taken out of
# already-served.sh, the fc45 arm goes red. A catch-up (catch-up: true) is not refused by the version it catches up: its
# plan holds only cells the channel lacks and its publish refuses to write any file the channel holds; catch-up with
# republish is refused, since one never rewrites a served file and the other does; a dry-run catch-up never reads the
# tree.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
act=$here/.github/actions/release-preflight
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
python3 -I - "$act/action.yml" "$tmp/step.sh" <<'PY'
import sys
t = open(sys.argv[1]).read()
body = t.split("      run: |\n", 1)[1]
open(sys.argv[2], "w").write("".join(l[8:] if l.startswith("        ") else l for l in body.splitlines(True)))
PY
mkdir -p "$tmp/bin"
cat > "$tmp/bin/curl" <<'STUB'
#!/bin/bash
out= url=${@: -1}
while [ $# -gt 0 ]; do case $1 in -o) out=$2; shift ;; esac; shift; done
echo "$url" >> "$TREE_DIR/asked"
case $url in
  */git/trees/*) cp "$TREE_DIR/tree.json" "$out" ;;
  */contents/devel/rolling/rpm/built/foo/1.5.0.commit) cat "$TREE_DIR/record" > "$out" ;;
  */contents/rpm/used/foo/1.2.3.tsv)
    case ${USED_CODE:-404} in 200) cat "$TREE_DIR/used-root" > "$out" ;; *) echo '{}' > "$out"; printf %s "${USED_CODE:-404}"; exit 0 ;; esac ;;
  */contents/*) echo '{"message":"Not Found"}' > "$out"; printf 404; exit 0 ;;
  *) echo '{"permissions":{"push":true},"visibility":"public","default_branch":"main"}' > "$out" ;;
esac
printf 200
STUB
chmod +x "$tmp/bin/curl"
cat > "$tmp/tree.json" <<'J'
{"truncated":false,"tree":[
 {"path":"rpm/fedora/44/x86_64/foo-1.2.3-1.fc44.x86_64.rpm"},
 {"path":"rpm/fedora/44/x86_64/foo-devel-1.4.0-1.fc44.x86_64.rpm"},
 {"path":"deb/debian/trixie/amd64/bar_2.0.0-1_amd64.deb"},
 {"path":"deb/debian/trixie/amd64/libbaz-dev_3.1.0_amd64.deb"},
 {"path":"rpm/fedora/44/x86_64/repodata/repomd.xml"},
 {"path":"rpm/fedora/44/noarch/qux-devel-0.5.0-1.fc44.noarch.rpm"},
 {"path":"rpm/fedora/45/x86_64/foo-devel-1.4.0-1.fc45.x86_64.rpm"},
 {"path":"staging/rpm/fedora/45/x86_64/foo-1.5.0-1.fc45.x86_64.rpm"},
 {"path":"staging/rpm/built/foo/1.5.0.commit"},
 {"path":"devel/rolling/rpm/fedora/45/x86_64/foo-1.5.0-1.fc45.x86_64.rpm"},
 {"path":"devel/rolling/rpm/built/foo/1.5.0.commit"},
 {"path":"devel/rolling/rpm/fedora/44/x86_64/foo-1.2.3-1.fc44.x86_64.rpm"},
 {"path":"rpm/fedora/45/x86_64/foo-1.8.0-1.fc45.x86_64.rpm"},
 {"path":"staging/rpm/fedora/45/x86_64/foo-1.8.0-1.fc45.x86_64.rpm"},
 {"path":"staging/rpm/fedora/45/x86_64/foo-1.6.0-1.git1700000000.0123abc.fc45.x86_64.rpm"},
 {"path":"staging/deb/debian/trixie/amd64/foo_1.6.0+git1700000000.0123abc_amd64.deb"}]}
J
export TREE_DIR=$tmp
run() { # run <publish> <ref-type> <tag> <packages> [republish] [kind] [releases]
  PATH=$tmp/bin:$PATH PUBLISH=$1 TARGET=Open-Mixer/open-mixer.github.io GPG_KEY=k PAGES_TOKEN=t REF=refs/tags/$3 \
    REF_TYPE=$2 REQUIRE_TAG=true TAG=$3 PACKAGES=$4 REPUBLISH=${5:-false} KIND=${6:-} RELEASES=${7:-} CATCH_UP=${CATCH_UP:-false} \
    NAME=${NAME_IN:-} GITHUB_OUTPUT=$tmp/gh-out GITHUB_ACTION_PATH=${ACT_PATH:-$act} bash "$tmp/step.sh" > "$tmp/out" 2>&1
}
run true tag v1.2.4 foo || { cat "$tmp/out"; fail "a new version was refused"; }
run true tag v1.2.3 foo && fail "an rpm version the channel serves passed"
grep -q 'rpm/fedora/44/x86_64/foo-1.2.3-1.fc44.x86_64.rpm' "$tmp/out" || { cat "$tmp/out"; fail "the refusal does not name the rpm"; }
run true tag v2.0.0 bar && fail "a deb version the channel serves passed"
grep -q 'bar_2.0.0-1_amd64.deb' "$tmp/out" || fail "the refusal does not name the deb"
run true tag v3.1.0 'libbaz-*' && fail "a deb without a revision, named by glob, passed"
grep -q 'libbaz-dev_3.1.0_amd64.deb' "$tmp/out" || fail "the glob refusal does not name the deb"
run true tag v1.4.0 foo || fail "another package at that version was refused (foo-devel is not foo)"
run true tag v1.2.3 foo true || fail "republish was refused"
run false tag v1.2.3 foo || fail "a dry run was refused"
: > "$tmp/asked"; run false tag v1.2.3 foo; ! grep -q git/trees "$tmp/asked" || fail "a dry run read the tree"
run true tag v1.2.3 '' || fail "no package list must skip the check"
run true tag v1.2.3 foo false deb || { cat "$tmp/out"; fail "a deb release was refused by the rpms of its own version"; }
run true tag v1.2.3 foo false rpm && fail "an rpm release passed over its own served rpm"
run true tag v2.0.0 bar false rpm || { cat "$tmp/out"; fail "an rpm release was refused by the debs of its own version"; }
run true tag v2.0.0 bar false deb && fail "a deb release passed over its own served deb"
grep -q 'bar_2.0.0-1_amd64.deb' "$tmp/out" || fail "the deb-kind refusal does not name the deb"
run true tag v1.2.3 foo false rpm 45 || { cat "$tmp/out"; fail "an fc45 release was refused by the fc44 rpm of its version"; }
run true tag v0.5.0 'qux-*' false rpm 45 || { cat "$tmp/out"; fail "an fc45 release was refused by the fc44 noarch rpm of its version"; }
run true tag v1.4.0 foo-devel false rpm 45 && fail "an fc45 release passed over the fc45 rpm of its version"
grep -q 'rpm/fedora/45/x86_64/foo-devel-1.4.0-1.fc45.x86_64.rpm' "$tmp/out" || { cat "$tmp/out"; fail "the fc45 refusal does not name the fc45 rpm"; }
run true tag v1.2.3 foo false rpm '44 45' && fail "a release for fc44 and fc45 passed over the fc44 rpm"
grep -q 'rpm/fedora/44/x86_64/foo-1.2.3-1.fc44.x86_64.rpm' "$tmp/out" || fail "the fc44+fc45 refusal does not name the fc44 rpm"
run true tag v2.0.0 bar false deb bookworm || { cat "$tmp/out"; fail "a bookworm release was refused by the trixie deb"; }
run true tag v2.0.0 bar false deb 'bookworm trixie' && fail "a release for trixie passed over the trixie deb"
CATCH_UP=true run true tag v1.2.3 foo false rpm 44 || { cat "$tmp/out"; fail "a catch-up was refused by the version it catches up"; }
grep -q 'catch-up of v1.2.3' "$tmp/out" || { cat "$tmp/out"; fail "a catch-up does not say why the already-served check is not run"; }
CATCH_UP=true run true tag v1.2.3 foo true rpm 44 && fail "catch-up with republish passed"
grep -q 'catch-up and republish' "$tmp/out" || { cat "$tmp/out"; fail "catch-up with republish is not refused by name"; }
: > "$tmp/asked"; CATCH_UP=true run false tag v1.2.3 foo || fail "a dry-run catch-up was refused"
! grep -q git/trees "$tmp/asked" || fail "a dry-run catch-up read the tree"
# SERVED AND USED refuses a tag release (republish-unused-version §5, Q2/Q4): the channel root serves foo 1.2.3 (build 1).
# Its USE record at production (rpm/used/foo/1.2.3.tsv) is absent: the release publishes build 2, said; it holds a build
# line or an install line: refused, quoting the line; it cannot be read (HTTP 500): NOT MEASURED, refused; no
# package-name to read it by: refused. Red-first: before, every served version was refused "bump the version".
: > "$tmp/gh-out"; NAME_IN=foo run true tag v1.2.3 foo false rpm 44 || { cat "$tmp/out"; fail "a tag release of a served, unused version was refused"; }
grep -qx 'build-number=2' "$tmp/gh-out" || { cat "$tmp/out" "$tmp/gh-out"; fail "a tag release of a served, unused version does not publish build 2"; }
grep -q '::notice::v1.2.3 is served and no USE record names it: this release publishes build 2 of it' "$tmp/out" || { cat "$tmp/out"; fail "the republish of an unused version does not say so"; }
printf 'build\t2026-12-07T10:12Z\tOpen-Mixer/omx-plugins@a1b2c3d\tfoo-1.2.3-1.fc44.x86_64\thttps://example.org/run/1\n' > "$tmp/used-root"
USED_CODE=200 NAME_IN=foo run true tag v1.2.3 foo false rpm 44 && { cat "$tmp/out"; fail "a tag release of a version a consumer build used passed"; }
grep -qF '::error::v1.2.3 is used at production: build Open-Mixer/omx-plugins@a1b2c3d 2026-12-07T10:12Z foo-1.2.3-1.fc44.x86_64 (https://example.org/run/1)' "$tmp/out" || { cat "$tmp/out"; fail "the refusal does not quote the build USE line"; }
grep -qF '::error::a used version is frozen: fix forward with a newer version' "$tmp/out" || { cat "$tmp/out"; fail "the refusal does not say a used version is fixed forward"; }
printf 'install\t2026-12-07T11:40Z\thost:box1\tfoo-1.2.3-1.fc44.x86_64\tfleet-upgrade\n' > "$tmp/used-root"
USED_CODE=200 NAME_IN=foo run true tag v1.2.3 foo false rpm 44 && { cat "$tmp/out"; fail "a tag release of a version a fleet host installed passed"; }
grep -qF 'is used at production: install host:box1' "$tmp/out" || { cat "$tmp/out"; fail "the refusal does not quote the install USE line"; }
USED_CODE=500 NAME_IN=foo run true tag v1.2.3 foo false rpm 44 && { cat "$tmp/out"; fail "a tag release passed although its USE record could not be read"; }
grep -qF 'NOT MEASURED' "$tmp/out" || { cat "$tmp/out"; fail "an unreadable USE record is not refused as NOT MEASURED"; }
run true tag v1.2.3 foo false rpm 44 && { cat "$tmp/out"; fail "a tag release of a served version with no package-name passed"; }
grep -qF 'no package-name and kind to read its USE records by' "$tmp/out" || { cat "$tmp/out"; fail "the refusal without a package-name does not say why"; }
# sabotage: used.sh answering unused always lets the used version through
sb=$tmp/sab-used; mkdir -p "$sb/release-preflight" "$sb/publish-rpms"
cp "$act/already-served.sh" "$sb/release-preflight/"; cp "$act/../publish-rpms/build-number.sh" "$sb/publish-rpms/"
printf '#!/bin/bash\nexit 1\n' > "$sb/release-preflight/used.sh"; chmod +x "$sb/release-preflight/used.sh"
printf 'build\t2026-12-07T10:12Z\tOpen-Mixer/omx-plugins@a1b2c3d\tfoo-1.2.3-1.fc44.x86_64\thttps://example.org/run/1\n' > "$tmp/used-root"
USED_CODE=200 NAME_IN=foo ACT_PATH=$sb/release-preflight run true tag v1.2.3 foo false rpm 44 || { cat "$tmp/out"; fail "sabotage: with used.sh answering unused, the used version was still refused: the arm does not observe used.sh"; }
echo "ok   a tag release of a served version publishes its next build number while unused, and is refused quoting each use once used; sabotage: used.sh made blind lets it through"
# a merge to devel (devel-version, require-tag false): its check runs first and a catch-up never skips it (F6a). The
# tree's foo 1.2.3 is served; a merge to devel carrying it with catch-up set must not take the catch-up branch.
# the caller's checkout a merge to devel runs in: A built foo 1.5.0 (the record names it), B changes .github/ alone after
# it, C changes src/ (R1)
repo=$tmp/repo; mkdir -p "$repo/src"; echo a > "$repo/src/a.c"
gitr() { git -C "$repo" -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false "$@"; }
gitr init -q; gitr add -A; gitr commit -q -m built; A=$(gitr rev-parse HEAD); echo "$A" > "$tmp/record"
mkdir -p "$repo/.github"; echo w > "$repo/.github/ci.yml"; gitr add -A; gitr commit -q -m workflow; B=$(gitr rev-parse HEAD)
echo c > "$repo/src/a.c"; gitr commit -q -am code; C=$(gitr rev-parse HEAD); gitr checkout -q "$B"
# every merge to devel below publishes into the one devel channel (LEVEL devel/rolling) and is judged against that tree
# ALONE (owner 2026-12-08, publish on build: already-served.sh ONLY_TREE); LEVEL_IN='' is a merge with no devel level
rundevel() { # rundevel <devel version> [catch-up] [releases]
  cd "$repo" && PATH=$tmp/bin:$PATH LEVEL=${LEVEL_IN-devel/rolling} NAME=foo EXEMPT=${EXEMPT_IN:-} CALLER=${CALLER_IN:-} BEFORE=${BEFORE:-} PUBLISH=true TARGET=Open-Mixer/open-mixer.github.io GPG_KEY=k PAGES_TOKEN=t REF=refs/heads/devel \
    REF_TYPE=branch REQUIRE_TAG=false TAG=devel PACKAGES=foo REPUBLISH=false KIND=rpm RELEASES=${3-44} CATCH_UP=${2:-false} \
    DEVEL_VERSION=$1 GITHUB_OUTPUT=$tmp/gh-out GITHUB_ACTION_PATH=${ACT_PATH:-$act} bash "$tmp/step.sh" > "$tmp/out" 2>&1; local rc=$?; cd "$here"; return $rc
}
rundevel 1.2.3 true && { cat "$tmp/out"; fail "a merge to devel with catch-up set skipped its version check"; }
grep -q 'a merge to devel never catches up' "$tmp/out" || { cat "$tmp/out"; fail "catch-up on a merge to devel is not refused by name"; }
rundevel 1.2.9 true && { cat "$tmp/out"; fail "a merge to devel of a new version passed with catch-up set"; }
grep -q 'catch-up of' "$tmp/out" && { cat "$tmp/out"; fail "a merge to devel took the catch-up branch"; }
echo "ok   a merge to devel never takes catch-up, and its version check runs first"
# a merge to devel of a version published already publishes nothing and stays GREEN only when nothing since the recorded
# build changes a package (.github/ alone): a notice names the served file and skip=true. A change to a package since it
# is RED, naming each path and the served version; a served version with no record of its build is red by name; a new
# version gives skip=false (F5, R1)
: > "$tmp/gh-out"; rundevel 1.5.0 false 45 || { cat "$tmp/out"; fail "a merge to devel changing .github/ alone since the build of a served version is red"; }
grep -qx 'skip=true' "$tmp/gh-out" || { cat "$tmp/out" "$tmp/gh-out"; fail "a merge to devel of a published version does not output skip=true"; }
grep -q '::notice::v1.5.0 is published already: devel/rolling/rpm/fedora/45/x86_64/foo-1.5.0-1.fc45.x86_64.rpm' "$tmp/out" || { cat "$tmp/out"; fail "the skip does not name the served file in a notice"; }
grep -q '::error::' "$tmp/out" && { cat "$tmp/out"; fail "a merge to devel that skips printed an error"; }
gitr checkout -q "$C"
# DEVEL IS ALWAYS REPUBLISHABLE (republish-unused-version §3): a package path changed since the recorded build BUILDS the
# next build number (staging holds foo-1.5.0-1: build 2), named in notices; red-first, before it refused "bump the version"
: > "$tmp/gh-out"; rundevel 1.5.0 false 45 || { cat "$tmp/out"; fail "a merge to devel changing src/ since the build of the served v1.5.0 was refused: devel is always republishable"; }
grep -q "::notice::src/a.c changes the package since $A, the build of the served v1.5.0: the next build number publishes it" "$tmp/out" || { cat "$tmp/out"; fail "the build does not name the changed path and the served version"; }
grep -qx 'skip=false' "$tmp/gh-out" && grep -qx 'build-number=2' "$tmp/gh-out" || { cat "$tmp/out" "$tmp/gh-out"; fail "a changed served version on devel does not build build 2"; }
grep -q '::notice::v1.5.0 is served as build 1: this merge to devel publishes build 2 of it' "$tmp/out" || { cat "$tmp/out"; fail "the republish does not say which build it publishes"; }
grep -q '::error::' "$tmp/out" && { cat "$tmp/out"; fail "a republish on devel printed an error"; }
# the recorded build IS this commit: nothing to publish, said in one notice (a skip with no notice is red)
echo "$C" > "$tmp/record"
: > "$tmp/gh-out"; rundevel 1.5.0 false 45 || { cat "$tmp/out"; fail "a merge to devel at the recorded build's own commit was red"; }
grep -qx 'skip=true' "$tmp/gh-out" || { cat "$tmp/out"; fail "a merge to devel at the recorded build's own commit builds again"; }
grep -q "::notice::v1.5.0 build 1 is the tree at $C: nothing to publish" "$tmp/out" || { cat "$tmp/out"; fail "a skip at the recorded commit does not say why"; }
echo "$A" > "$tmp/record"
gitr checkout -q "$B"
# B1: a served version with no record (1.2.3) is judged by the push itself, github.event.before..HEAD: .github/ alone is
# green with a notice naming the missing record; src/ is red by name; no readable before is red by name
# a change that cannot be judged BUILDS, by name, never a silent skip (republish-unused-version §3.3)
: > "$tmp/gh-out"; rundevel 1.2.3 || { cat "$tmp/out"; fail "a merge to devel of a served version with no record and no before was refused"; }
grep -q "::notice::v1.2.3 is served, devel/rolling/rpm/built/foo/1.2.3.commit does not record the commit that built it, and this push (github.event.before..HEAD) cannot be read (its base is 'none'): the next build number publishes this tree" "$tmp/out" || { cat "$tmp/out"; fail "a served version without a record and no before does not build by name"; }
grep -qx 'build-number=2' "$tmp/gh-out" || { cat "$tmp/out" "$tmp/gh-out"; fail "an unjudgeable served version does not build its next build number"; }
: > "$tmp/gh-out"; BEFORE=0000000000000000000000000000000000000000 rundevel 1.2.3 || { cat "$tmp/out"; fail "a push whose before is all zeros was refused"; }
grep -qx 'skip=false' "$tmp/gh-out" || { cat "$tmp/out"; fail "a push whose before is all zeros skipped"; }
: > "$tmp/gh-out"; BEFORE=$A rundevel 1.2.3 || { cat "$tmp/out"; fail "a push changing .github/ alone at a served version with no record is red"; }
grep -qx 'skip=true' "$tmp/gh-out" || { cat "$tmp/out"; fail "a push changing .github/ alone at a served version with no record does not skip"; }
grep -q '::notice::v1.2.3 is served and devel/rolling/rpm/built/foo/1.2.3.commit does not record the commit that built it; this push (github.event.before..HEAD) changes no package' "$tmp/out" || { cat "$tmp/out"; fail "the green skip does not name the missing record"; }
grep -q '::notice::v1.2.3 build 1 and .* differ in no package path: nothing to publish' "$tmp/out" || { cat "$tmp/out"; fail "the exempt-only skip does not say why it publishes nothing"; }
# GATE: a bump-exempt over every path is refused by the preflight before it judges anything
EXEMPT_IN='**' BEFORE=$A rundevel 1.2.3 && { cat "$tmp/out"; fail "the preflight took bump-exempt '**'"; }
grep -qF "::error::bump-exempt glob '**' covers every path" "$tmp/out" || { cat "$tmp/out"; fail "the preflight's refusal of '**' is not named"; }
gitr checkout -q "$C"
: > "$tmp/gh-out"; BEFORE=$B rundevel 1.2.3 || { cat "$tmp/out"; fail "a push changing src/ at a served version with no record was refused"; }
grep -q '::notice::src/a.c changes the package in this push (github.event.before..HEAD), and the served v1.2.3 has no build record' "$tmp/out" || { cat "$tmp/out"; fail "the build of a push without a record does not name src/a.c"; }
grep -qx 'build-number=2' "$tmp/gh-out" || { cat "$tmp/out"; fail "a push changing src/ at a served version does not build build 2"; }
gitr checkout -q "$B"
echo 0000000000000000000000000000000000000000 > "$tmp/record"
: > "$tmp/gh-out"; rundevel 1.5.0 false 45 || { cat "$tmp/out"; fail "a record naming a commit the checkout cannot reach was refused"; }
grep -qx 'skip=false' "$tmp/gh-out" || { cat "$tmp/out"; fail "a record naming a commit the checkout cannot reach skipped: it cannot be judged, so it builds"; }
echo "$A" > "$tmp/record"
# G1a: a push is judged by the bump-exempt its caller workflow had at github.event.before. D widens it to tools/** and
# adds tools/x.py in one push from B (where release.yml is absent: ''): red, naming both values; D2 only widens it.
relyml() { mkdir -p "$repo/.github/workflows"; printf 'jobs:\n  rpm:\n    uses: Open-Mixer/.github/.github/workflows/build-rpm.yml@openmixer-v1\n    with:\n      bump-exempt: %s\n' "'$1'" > "$repo/.github/workflows/release.yml"; }
gitr checkout -q -b widen "$B"; relyml 'tools/**'; mkdir -p "$repo/tools"; echo t > "$repo/tools/x.py"; gitr add -A; gitr commit -q -m widen-and-change
cref=Open-Mixer/foo/.github/workflows/release.yml@refs/heads/devel
: > "$tmp/gh-out"; EXEMPT_IN='tools/**' CALLER_IN=$cref BEFORE=$B rundevel 1.5.0 false 45 || { cat "$tmp/out"; fail "a push widening bump-exempt over tools/x.py was refused"; }
grep -qF "bump-exempt is '' at the build and 'tools/**' at HEAD" "$tmp/out" || { cat "$tmp/out"; fail "the push does not show both bump-exempt values, read at the build its diff starts from"; }
grep -qF "::notice::tools/x.py changes the package since $A" "$tmp/out" || { cat "$tmp/out"; fail "the push does not name tools/x.py"; }
grep -qx 'skip=false' "$tmp/gh-out" || { cat "$tmp/out"; fail "a push widening bump-exempt over a changed tools/x.py skipped: judged by the build's value, it is packaged"; }
gitr checkout -q -b widen-only "$B"; relyml 'tools/**'; gitr add -A; gitr commit -q -m widen-only
: > "$tmp/gh-out"; EXEMPT_IN='tools/**' CALLER_IN=$cref BEFORE=$B rundevel 1.5.0 false 45 || { cat "$tmp/out"; fail "a push that only widens bump-exempt was refused"; }
grep -qF "bump-exempt is '' at the build and 'tools/**' at HEAD" "$tmp/out" || { cat "$tmp/out"; fail "the widening push does not name both values"; }
gitr checkout -q "$B"
# with a record the diff starts at the build, so bump-exempt is read there: the first push of devel (before all zeros)
# at the recorded, served v1.5.0, changing .github/ alone, stays green
: > "$tmp/gh-out"; CALLER_IN=$cref BEFORE=0000000000000000000000000000000000000000 rundevel 1.5.0 false 45 ||
    { cat "$tmp/out"; fail "a first push of devel (before all zeros) at a recorded version changing .github/ alone was refused"; }
grep -qx 'skip=true' "$tmp/gh-out" || { cat "$tmp/out"; fail "the first push of devel at a recorded version does not skip"; }
: > "$tmp/gh-out"; rundevel 1.2.9 || { cat "$tmp/out"; fail "a merge to devel of a new version was refused"; }
grep -qx 'skip=false' "$tmp/gh-out" || { cat "$tmp/out" "$tmp/gh-out"; fail "a merge to devel of a new version does not output skip=false"; }
# PUBLISH ON BUILD (owner 2026-12-08): v1.8.0 is served by the root and staging (build 1) but NOT by devel/rolling. The
# merge is judged against devel/rolling alone, so it builds and publishes there (skip=false), with the next build number of
# every level (build 2, never a second set of bytes under build 1). Red before: it skipped as "published already" and
# devel/rolling never received it. The negative: the root and staging still count for every other run, a tag release and
# a dispatched staged run of v1.8.0 are still judged served.
: > "$tmp/gh-out"; rundevel 1.8.0 false 45 || { cat "$tmp/out"; fail "a merge to devel of a version devel/rolling lacks was refused"; }
grep -qx 'skip=false' "$tmp/gh-out" && grep -qx 'build-number=2' "$tmp/gh-out" || { cat "$tmp/out" "$tmp/gh-out"; fail "a merge to devel of a version the root and staging serve but devel/rolling lacks does not build build 2 into devel/rolling"; }
grep -q 'published already' "$tmp/out" && { cat "$tmp/out"; fail "a merge to devel was judged by what the root or staging serve"; }
run true tag v1.8.0 foo false rpm 45 && { cat "$tmp/out"; fail "a tag release of v1.8.0, which the root serves, was not judged served"; }
grep -q 'v1.8.0 is published already: rpm/fedora/45/x86_64/foo-1.8.0-1.fc45.x86_64.rpm' "$tmp/out" || { cat "$tmp/out"; fail "the tag release's served check does not name the root's file"; }
echo "ok   a merge to devel is judged against devel/rolling alone: a version the root and staging serve but devel/rolling lacks builds into it; a tag release still counts the root"
echo "ok   a merge to devel of a published version builds its next build number when a package path changed, and publishes nothing, saying why, when none did"
# BUILD ONCE (owner 2026-11-24/27): a merge to devel outside a wave (OMX_DEVEL_CHANNEL unset, so the level is empty)
# builds and publishes nothing, green: staging receives a wave's bytes by its promotion alone. Before this, a new version
# there gave skip=false and the build published it into staging, a second build of what a wave held (libdiginet 0.1.11,
# libdiginet run 46159610686; .github promote-wave run 46165668682 refused it). The tree is not even read.
: > "$tmp/gh-out"; : > "$tmp/asked"; LEVEL_IN='' rundevel 1.2.9 || { cat "$tmp/out"; fail "a merge to devel outside a wave was red"; }
grep -qx 'skip=true' "$tmp/gh-out" || { cat "$tmp/out" "$tmp/gh-out"; fail "a merge to devel outside a wave does not output skip=true: it would build v1.2.9 into staging"; }
grep -q '::notice::a merge to devel outside a wave (OMX_DEVEL_CHANNEL unset) builds and publishes nothing' "$tmp/out" || { cat "$tmp/out"; fail "the skip outside a wave does not say why"; }
! grep -q git/trees "$tmp/asked" || fail "a merge to devel outside a wave read the channel tree"
: > "$tmp/gh-out"; LEVEL_IN='' rundevel 1.5.0 false 45 || { cat "$tmp/out"; fail "a merge to devel outside a wave of a served version was red"; }
grep -qx 'skip=true' "$tmp/gh-out" || { cat "$tmp/out"; fail "a merge to devel outside a wave of a served version does not skip"; }
# the same new version inside a wave still builds (skip=false)
: > "$tmp/gh-out"; rundevel 1.2.9 || { cat "$tmp/out"; fail "a wave's merge to devel of a new version was refused"; }
grep -qx 'skip=false' "$tmp/gh-out" || { cat "$tmp/out"; fail "a wave's merge to devel of a new version does not build"; }
# sabotage: the outside-a-wave guard taken out of the step, a merge with no devel level no longer skips: it reaches the
# devel judgement, which refuses a judgement with no tree (ONLY_TREE needs DEVEL_TREE) rather than build into staging
sed '/^# BUILD ONCE (owner 2026-11-24\/27)/,/^fi$/d' "$tmp/step.sh" > "$tmp/step-sab.sh"
! cmp -s "$tmp/step.sh" "$tmp/step-sab.sh" || fail "sabotage: the outside-a-wave guard was not found in the step"
cp "$tmp/step.sh" "$tmp/step-real.sh"; cp "$tmp/step-sab.sh" "$tmp/step.sh"
: > "$tmp/gh-out"; LEVEL_IN='' rundevel 1.2.9 && { cat "$tmp/out"; fail "sabotage: without the guard a merge with no devel level passed"; }
grep -qx 'skip=true' "$tmp/gh-out" && { cat "$tmp/out" "$tmp/gh-out"; fail "sabotage: without the guard a merge outside a wave still skipped"; }
grep -q 'ONLY_TREE needs DEVEL_TREE' "$tmp/out" || { cat "$tmp/out"; fail "sabotage: without the guard the devel judgement did not refuse a missing tree by name"; }
cp "$tmp/step-real.sh" "$tmp/step.sh"
echo "ok   a merge to devel outside a wave builds and publishes nothing (build once); sabotage: without the guard it no longer skips and the devel judgement refuses it"
# a dispatched staged run (staged-version, not a merge to devel): a snapshot of a version the channel root or staging
# holds as a REAL build is refused, naming the file; one whose only builds are snapshots, or that nothing holds, passes (F3)
runstaged() { # runstaged <version> [kind] [releases]
  PATH=$tmp/bin:$PATH PUBLISH=true TARGET=Open-Mixer/open-mixer.github.io GPG_KEY=k PAGES_TOKEN=t REF=refs/heads/feature \
    REF_TYPE=branch REQUIRE_TAG=false TAG=feature PACKAGES=foo REPUBLISH=false KIND=${2:-rpm} RELEASES=${3:-} CATCH_UP=false \
    STAGED_VERSION=$1 GITHUB_OUTPUT=$tmp/gh-out GITHUB_ACTION_PATH=${ACT_PATH:-$act} bash "$tmp/step.sh" > "$tmp/out" 2>&1
}
runstaged 1.5.0 && { cat "$tmp/out"; fail "a staged snapshot of a version staging holds as a real build passed"; }
grep -q 'staging/rpm/fedora/45/x86_64/foo-1.5.0-1.fc45.x86_64.rpm' "$tmp/out" || { cat "$tmp/out"; fail "the staged refusal does not name the real staged file"; }
grep -q 'a snapshot of a published version is retired: bump the version on devel' "$tmp/out" || { cat "$tmp/out"; fail "the staged refusal does not say to bump the version on devel"; }
runstaged 1.2.3 && { cat "$tmp/out"; fail "a staged snapshot of a version the channel root holds passed"; }
grep -q 'rpm/fedora/44/x86_64/foo-1.2.3-1.fc44.x86_64.rpm' "$tmp/out" || { cat "$tmp/out"; fail "the staged refusal does not name the channel root's file"; }
runstaged 1.6.0 || { cat "$tmp/out"; fail "a staged snapshot was refused by an earlier snapshot of its version"; }
runstaged 1.6.0 deb || { cat "$tmp/out"; fail "a staged deb snapshot was refused by an earlier +git snapshot of its version"; }
runstaged 1.7.0 || { cat "$tmp/out"; fail "a staged snapshot of a version nothing holds was refused"; }
mkdir -p "$tmp/trunc"; jq '.truncated = true' "$tmp/tree.json" > "$tmp/trunc/tree.json"
TREE_DIR=$tmp/trunc runstaged 1.7.0 && { cat "$tmp/out"; fail "a staged run passed over a truncated tree"; }
grep -q 'is truncated: cannot prove v1.7.0 unpublished' "$tmp/out" || { cat "$tmp/out"; fail "a truncated tree is not refused by name for a staged run"; }
echo "ok   a staged snapshot of a version published as a real build is refused by name; snapshots alone do not refuse"
# sabotage: already-served.sh without the per-release filter refuses the fc45 release again
mkdir -p "$tmp/sab"
sed '/^  if \[ -n "\${RELEASES:-}" \]; then$/,/^  fi$/d' "$act/already-served.sh" > "$tmp/sab/already-served.sh"
! cmp -s "$act/already-served.sh" "$tmp/sab/already-served.sh" || fail "sabotage: the per-release filter was not found"
chmod +x "$tmp/sab/already-served.sh"
ACT_PATH=$tmp/sab run true tag v1.2.3 foo false rpm 45 && fail "sabotage: without the per-release filter the fc45 release still passed"
grep -q 'foo-1.2.3-1.fc44.x86_64.rpm' "$tmp/out" || { cat "$tmp/out"; fail "sabotage: the red does not name the fc44 rpm"; }
echo "ok   sabotage: without the per-release filter the fc45 release is red"
echo "ok   release-preflight-served: 52 arms"
