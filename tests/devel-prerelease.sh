#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# A public repository's devel tag on GitHub-hosted runners (owner 2026-12-13): its build dependencies come from the draft
# release devel/<tag>-deps our hosts packed, and its signed packages go back as the prerelease devel/<tag>, which the
# devel channel's GitHub intake imports. Proves, with real rpms signed by a throwaway key and a fake gh:
#   - attach: a package of another version is REFUSED and nothing is attached; an unsigned rpm, or one signed by another
#     key, is REFUSED; the release stays a DRAFT until every kind the commit packages is there, then is published;
#     a deb is attached under <name>_<version>_<suite>_<arch>.deb;
#   - deps-set: no set = nothing found (the tag reads base-url as before); a file that does not match SHA256SUMS
#     (tampered) and an rpm not signed by a pinned key are REFUSED and nothing is configured; a good set is configured;
#   - the workflows: the devel-prerelease job needs the whole build green (a failed cell attaches nothing), the build reads
#     the set and never add-openmixer with one, and the live wait on pkg.0cs.lan never runs for a devel tag.
#   - the reports: a build whose preflight is red, and one that a red job kept from beginning (release-stopped.yml), are reported
#     to our hosts like a red build; a green release, a build that was not asked for and a private repository are not (REPORT-MARK).
#   - deps-set: the empty set (no checksum line, no file: a tag with no channel dependency) configures nothing and exits 0;
#     a file with no checksum line is REFUSED (EMPTY-SET-MARK).
# Sabotage: each guard (VERSION-MARK, SIGNED-MARK, WHOLE-MARK, SUMS-MARK, EMPTY-SET-MARK both ways, the build-green condition) removed goes red.
#
#   devel-prerelease.sh
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
root=$here/..
act=$root/.github/actions/devel-prerelease
deps=$root/.github/actions/devel-deps
work=$(mktemp -d)
trap 'gpgconf --homedir "$work/gnupg" --kill all >/dev/null 2>&1 || true; rm -rf "$work"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok   $*"; }
{ command -v rpmbuild && command -v rpmsign; } >/dev/null || fail "rpmbuild and rpmsign are needed (rpm-build, rpm-sign)"

# --- a throwaway signing key, and a foreign one ---
export GNUPGHOME=$work/gnupg; mkdir -m 700 "$GNUPGHOME"
mkkey() { gpg --batch -q --passphrase '' --quick-gen-key "$1" ed25519 sign never 2>/dev/null
  gpg --batch --with-colons --list-keys "$1" | awk -F: '$1 == "fpr" { print $10; exit }'; }
good=$(mkkey 'Test Packages <good@example.org>') bad=$(mkkey 'Someone Else <bad@example.org>')
mkdir -p "$work/keys"; gpg --batch -q --armor --export "$good" > "$work/keys/good.asc"
goodid=$(tr 'A-F' 'a-f' <<<"${good: -16}")

# --- real rpms: <name>-<version>-1.fc45.noarch.rpm ---
mkrpm() { # <name> <version> <out dir>
  local top=$work/rpmtop-$1-$2; mkdir -p "$top"/{SPECS,BUILD,RPMS,SRPMS,SOURCES}
  printf 'Name: %s\nVersion: %s\nRelease: 1%%{?dist}\nSummary: t\nLicense: GPL-3.0-or-later\nBuildArch: noarch\n%%description\nt\n%%files\n' "$1" "$2" > "$top/SPECS/t.spec"
  rpmbuild -bb -D "_topdir $top" -D 'dist .fc45' "$top/SPECS/t.spec" >/dev/null 2>&1 || fail "rpmbuild $1 $2"
  mkdir -p "$3"; cp "$top"/RPMS/noarch/*.rpm "$3/"
}
sign() { rpmsign --addsign -D "_gpg_name $1" -D '_gpg_path '"$GNUPGHOME" "${@:2}" >/dev/null 2>&1 || fail "rpmsign"; }

# --- a fake gh: releases are directories, a draft carries .draft ---
mkdir -p "$work/bin" "$work/gh"
cat > "$work/bin/gh" <<'X'
#!/bin/bash
st=$GHSTATE
if [ "$1" = api ]; then cat "$GHTREE"; exit 0; fi
[ "$1" = release ] || exit 9
op=$2 rel=$3; shift 3
d=$st/${rel//\//%}
args=() json=; while [ $# -gt 0 ]; do case $1 in -R|--target|--title|--notes) shift 2 ;; --json) json=1; shift 2 ;; --jq) shift 2 ;; -D) dl=$2; shift 2 ;; -p) pats+=("$2"); shift 2 ;; --*) shift ;; *) args+=("$1"); shift ;; esac; done
case $op in
  view) [ -d "$d" ] || exit 1; [ -z "$json" ] || ls "$d" ;;
  create) [ ! -d "$d" ] || exit 1; mkdir -p "$d"; touch "$d/.draft" ;;
  upload) [ -d "$d" ] || exit 1; cp "${args[@]}" "$d/" ;;
  edit) rm -f "$d/.draft" ;;
  download) [ -d "$d" ] || exit 1; shopt -s nullglob; for f in "$d"/*; do b=$(basename "$f"); for p in "${pats[@]}"; do [[ $b == $p ]] && cp "$f" "$dl/"; done; done; exit 0 ;;
esac
X
chmod +x "$work/bin/gh"
# createrepo_c and dpkg-deb as fakes where the host lacks them: what is checked is what the scripts decide
cat > "$work/bin/createrepo_c" <<'X'
#!/bin/bash
mkdir -p "${@: -1}/repodata"
X
cat > "$work/bin/dpkg-deb" <<'X'
#!/bin/bash
# -f <file> <field>: the fields live in the file itself, one "Field: value" per line
[ "$1" = -f ] && sed -n "s/^$3: //p" "$2"
X
cat > "$work/bin/dpkg-scanpackages" <<'X'
#!/bin/bash
ls
X
chmod +x "$work/bin/"*
export PATH=$work/bin:$PATH GHSTATE=$work/gh GH_REPO=Open-Mixer/example GITHUB_SHA=c0ffee GHTREE=$work/tree
reset() { rm -rf "${GHSTATE:?}"/*; }
asset_list() { ls "$GHSTATE/devel%$1" 2>/dev/null; }

# --- attach ---
mkrpm omx-t 0.40.0 "$work/r40"; sign "$good" "$work"/r40/*.rpm
mkrpm omx-t 0.39.0 "$work/r39"; sign "$good" "$work"/r39/*.rpm
mkrpm omx-t 0.40.0 "$work/r40u"
mkrpm omx-t 0.40.0 "$work/r40b"; sign "$bad" "$work"/r40b/*.rpm
mkdeb() { mkdir -p "$1/trixie"; printf 'Package: omx-t\nVersion: %s\nArchitecture: amd64\n' "$2" > "$1/trixie/omx-t_$2_amd64.deb"; }
mkdeb "$work/d40" 0.40.0-1; mkdeb "$work/d39" 0.39.0-1
printf 'packaging/omx-t.spec\ndebian/control\nsrc/a.c\n' > "$work/tree"
at() { SIGN_KEYID=$goodid bash "${ATTACH:-$act/attach.sh}" "$@" > "$work/msg" 2>&1; }

reset; at rpm "$work/r39" v0.40.0 && fail "attach took an rpm of 0.39.0 for v0.40.0"
grep -q 'REFUSED' "$work/msg" && [ -z "$(asset_list v0.40.0)" ] || fail "a wrong-version rpm was not refused with nothing attached: $(cat "$work/msg")"
reset; at deb "$work/d39" v0.40.0 && fail "attach took a deb of 0.39.0 for v0.40.0"
[ -z "$(asset_list v0.40.0)" ] || fail "a wrong-version deb attached something"
ok "attach: a package of another version than the tag is REFUSED, nothing attached (VERSION-MARK)"

reset; at rpm "$work/r40u" v0.40.0 && fail "attach took an unsigned rpm"
reset; at rpm "$work/r40b" v0.40.0 && fail "attach took an rpm signed by another key"
grep -q 'not signed by' "$work/msg" && [ -z "$(asset_list v0.40.0)" ] || fail "a foreign signature was not refused by name: $(cat "$work/msg")"
ok "attach: an unsigned rpm and one signed by another key are REFUSED, nothing attached (SIGNED-MARK)"

reset; at rpm "$work/r40" v0.40.0 || fail "a good rpm set was refused: $(cat "$work/msg")"
[ -e "$GHSTATE/devel%v0.40.0/.draft" ] || fail "the release was published with its deb kind missing"
at deb "$work/d40" v0.40.0 || fail "a good deb set was refused: $(cat "$work/msg")"
[ ! -e "$GHSTATE/devel%v0.40.0/.draft" ] || fail "the release stayed a draft with both kinds there"
asset_list v0.40.0 | grep -qx 'omx-t_0.40.0-1_trixie_amd64.deb' || fail "the deb is not named <name>_<version>_<suite>_<arch>.deb: $(asset_list v0.40.0)"
reset; printf 'packaging/omx-t.spec\n' > "$work/tree"; at rpm "$work/r40" v0.40.0
[ ! -e "$GHSTATE/devel%v0.40.0/.draft" ] || fail "an rpm-only repository's release stayed a draft"
printf 'packaging/omx-t.spec\ndebian/control\n' > "$work/tree"
ok "attach: the release stays a DRAFT until every kind the commit packages is there, then it is published (WHOLE-MARK)"

# --- deps-set ---
ds() { KEYS_DIR=$work/keys DEPS_DIR=$work/deps ETC=$work/etc RPMDB=$work/rpmdb bash "${DEPS:-$deps/deps-set.sh}" "$@" > "$work/msg" 2>&1; }
mkdir -p "$work/etc/yum.repos.d" "$work/etc/apt/sources.list.d" "$work/etc/apt/preferences.d" "$work/rpmdb"
reset
[ -z "$(KEYS_DIR=$work/keys bash "$deps/deps-set.sh" find v0.40.0)" ] || fail "find named a set that does not exist"
mkset() { # <files dir>
  reset; local d=$GHSTATE/devel%v0.40.0-deps; mkdir -p "$d"; touch "$d/.draft"
  (cd "$1" && sha256sum -- *.rpm > "$d/SHA256SUMS" && tar -cf "$d/deps.tar" -- *.rpm)
}
mkset "$work/r40"
[ "$(bash "$deps/deps-set.sh" find v0.40.0)" = devel/v0.40.0-deps ] || fail "find did not name the set"
ds rpm devel/v0.40.0-deps 45 x86_64 || fail "a good set was refused: $(cat "$work/msg")"
grep -q 'priority=1' "$work/etc/yum.repos.d/omx-deps.repo" || fail "the set's repository is not configured first"
grep -q '^\[openmixer' "$work/etc/yum.repos.d/omx-deps.repo" || fail "the set's repository has no openmixer name: build-rpm/floors.sh takes its packages for somebody else's"
ok "deps-set: no set finds nothing (base-url as before); a good set is configured as the first repository"

rm -f "$work/etc/yum.repos.d/omx-deps.repo"
cp -r "$work/r40" "$work/r40t"; printf 'x' >> "$(ls "$work"/r40t/*.rpm)"; mkset "$work/r40t"; (cd "$work/r40" && sha256sum -- *.rpm > "$GHSTATE/devel%v0.40.0-deps/SHA256SUMS")
ds rpm devel/v0.40.0-deps 45 x86_64 && fail "a tampered dependency was configured"
grep -q 'SHA256SUMS' "$work/msg" && [ ! -e "$work/etc/yum.repos.d/omx-deps.repo" ] || fail "a tampered file was not refused by name, or something was configured: $(cat "$work/msg")"
ok "deps-set: a file that does not match SHA256SUMS (tampered) is REFUSED, nothing configured (SUMS-MARK)"

mkset "$work/r40b"
ds rpm devel/v0.40.0-deps 45 x86_64 && fail "a dependency signed by another key was configured"
[ ! -e "$work/etc/yum.repos.d/omx-deps.repo" ] || fail "a foreign-signed set configured a repository"
ok "deps-set: an rpm not signed by a pinned key is REFUSED, nothing configured (SIGNED-MARK)"

emptyset() { # <tar member or empty>: the set with no checksum line, deps.tar holding that file or nothing
  reset; local d=$GHSTATE/devel%v0.40.0-deps; mkdir -p "$d"; touch "$d/.draft"
  printf '# the empty set: no package of our channel is a build dependency of v0.40.0\n' > "$d/SHA256SUMS"
  if [ -n "$1" ]; then (cd "$(dirname "$1")" && tar -cf "$d/deps.tar" -- "$(basename "$1")"); else tar -cf "$d/deps.tar" -T /dev/null; fi
}
rm -f "$work/etc/yum.repos.d/omx-deps.repo" "$work/etc/apt/sources.list.d/omx-deps.list"
for k in "rpm 45 x86_64" "rpm 45 aarch64" "deb trixie amd64" "deb trixie arm64"; do
  emptyset ''
  # shellcheck disable=SC2086 # the cell's three words
  ds ${k%% *} devel/v0.40.0-deps ${k#* } || fail "the empty set was refused for $k: $(cat "$work/msg")"
  grep -q 'nothing to configure' "$work/msg" || fail "the empty set did not say so for $k: $(cat "$work/msg")"
done
[ ! -e "$work/etc/yum.repos.d/omx-deps.repo" ] && [ ! -e "$work/etc/apt/sources.list.d/omx-deps.list" ] || fail "the empty set configured a repository"
r40rpm=("$work"/r40/*.rpm); emptyset "${r40rpm[0]}"
ds rpm devel/v0.40.0-deps 45 x86_64 && fail "a set with a file but no checksum line was accepted"
[ ! -e "$work/etc/yum.repos.d/omx-deps.repo" ] || fail "a set with a file but no checksum line configured a repository"
ok "deps-set: the empty set (no checksum line, no file) configures nothing and exits 0 in every cell; a file with no checksum line is REFUSED (EMPTY-SET-MARK)"

# --- the workflows ---
wf_check() { # <workflow file>: 0 when the wiring holds
  python3 -I - "$1" <<'PY'
import sys, yaml
w = yaml.safe_load(open(sys.argv[1]))
j = w["jobs"]; go = j["devel-prerelease-go"]; dp = j["devel-prerelease"]
assert "build" in go["needs"] and "devel-prerelease-go" in dp["needs"], "devel-prerelease does not wait for the whole build"
assert "needs.build.result == 'success'" in go["if"], "devel-prerelease runs without the whole build green"
assert "needs.preflight.outputs.deps-release != ''" in go["if"], "devel-prerelease runs without a dependency set"
assert "always()" not in dp["if"] and "cancelled()" not in dp["if"], "devel-prerelease runs past a skipped gate"
rp = j["report"]
assert {"build", "devel-prerelease"} <= set(rp["needs"]), "the report does not wait for every build and the hand-over"
assert rp["if"].replace("${{", "").strip().startswith("!cancelled()"), "a red build is not reported"
assert "self-hosted" in rp["runs-on"], "the report does not run on our own runner (it posts on our bus)"
assert "needs.build.result == 'success' && needs.devel-prerelease.result == 'success'" in rp["steps"][0]["env"]["RESULT"], "the report calls a red run green"
assert "needs.preflight.outputs.deps-release == ''" in j["live"]["if"], "the live wait on our channel runs for a devel tag"
steps = j["build"]["steps"]
add = [s for s in steps if "add-openmixer" in s.get("uses", "")][0]
assert add["if"].startswith("needs.preflight.outputs.deps-release == '' && ("), "add-openmixer reads base-url with a dependency set"
ds = [s for s in steps if "devel-deps" in s.get("uses", "")][0]
assert steps.index(ds) < steps.index(add) and ds["if"] == "needs.preflight.outputs.deps-release != ''", "the build does not take the set"
PY
}
for wf in build-rpm.yml build-deb.yml; do
  f=$root/.github/workflows/$wf
  wf_check "$f" >/dev/null 2>&1 || { wf_check "$f"; fail "$wf: the devel-prerelease wiring"; }
done
ok "build-rpm.yml, build-deb.yml: the prerelease needs the whole build green, the build reads the set alone, no live wait; the report needs every build, runs on our runner whatever the result, and says red unless all is green"

# --- when a report is sent: the job's own condition, read with what GitHub gives it (REPORT-MARK) ---
report_when() { # <workflow file>: 0 when the report runs in each case it is owed in, and in no other
  python3 -I - "$1" <<'PY'
import json, re, sys, yaml
expr = yaml.safe_load(open(sys.argv[1]))["jobs"]["report"]["if"].strip()[3:-2]
def runs(needs, private=False, ref="refs/tags/v1.2.3", cancelled=False):
    ctx = {"github": {"event_name": "push", "ref": ref, "event": {"repository": {"private": private}}}, "inputs": {"target-repo": "", "needs": json.dumps(needs)}, "needs": needs}
    def get(path):
        cur = ctx
        for k in path.split("."): cur = (cur or {}).get(k)
        return "" if cur is None else cur
    e = expr.replace("fromJSON(inputs.needs).*.result", "RESULTS")
    e = re.sub(r"\b(?:github|inputs|needs)(?:\.[A-Za-z0-9_-]+)+", lambda m: "get(%r)" % m.group(0), e)
    e = re.sub(r"!(?!=)", " not ", e.replace("||", " or ").replace("&&", " and ")).replace("false", "False")
    return bool(eval(e, {"__builtins__": {}}, {"get": get, "RESULTS": [n["result"] for n in needs.values()], "contains": lambda a, b: b in a, "startsWith": lambda a, b: a.startswith(b), "cancelled": lambda: cancelled}))
if "stopped" in sys.argv[1].rsplit("/", 1)[1]:
    def job(*r): return {"j%d" % i: {"result": x, "outputs": {}} for i, x in enumerate(r)}
    owed = [job("failure", "success", "skipped", "skipped"), job("success", "cancelled", "skipped", "skipped")]
    none = [job("success", "success", "success", "success"), job("success", "skipped", "success", "skipped")]
else:
    def job(result, **out): return {"preflight": {"result": result, "outputs": {k.replace("_", "-"): v for k, v in out.items()}}}
    owed = [job("success", deps_release="devel/v1.2.3-deps", count="2"), job("failure"), job("cancelled")]
    none = [job("skipped"), job("success", deps_release="", count="2"), job("success", deps_release="devel/v1.2.3-deps", count="0")]
for n in owed:
    assert runs(n), "no report for %s" % n
    assert not runs(n, private=True) and not runs(n, ref="refs/heads/devel") and not runs(n, cancelled=True), "a report of a private repository, a branch or a cancelled run for %s" % n
for n in none: assert not runs(n), "a report for %s" % n
PY
}
for wf in build-rpm.yml build-deb.yml release-stopped.yml; do
  report_when "$root/.github/workflows/$wf" >/dev/null 2>&1 || { report_when "$root/.github/workflows/$wf"; fail "$wf: when the report is sent (REPORT-MARK)"; }
done
# the posting step as the runner runs it, with a script that says what it was given
mkdir -p "$work/home/.local/share/omx/ops-run/ops/tools"
printf '#!/bin/bash\nprintf "%%s|" "$@" "by=${GHR_STOPPED_BY:-}"; [ "$1" != --stopped ] || cat\n' > "$work/home/.local/share/omx/ops-run/ops/tools/gh-release-report.sh"
post_step() { python3 -I -c 'import sys, yaml; print(yaml.safe_load(open(sys.argv[1]))["jobs"]["report"]["steps"][0]["run"])' "$root/.github/workflows/$1" > "$work/post.sh"
  HOME=$work/home REPO=r TAG=v1.2.3 RESULT=red RUN_URL=https://run REL_URL=https://rel NEEDS='{"check": {"result": "failure"}}' bash -e "$work/post.sh"; }
[ "$(post_step release-stopped.yml)" = '--stopped|r|v1.2.3|https://run|https://rel|by=|{"check": {"result": "failure"}}' ] || fail "release-stopped.yml: the report is not given the needs: $(post_step release-stopped.yml)"
[ "$(GHR_STOPPED_BY=preflight post_step build-deb.yml)" = 'r|v1.2.3|deb|red|https://run|https://rel|by=preflight|' ] || fail "build-deb.yml: the report's words changed: $(GHR_STOPPED_BY=preflight post_step build-deb.yml)"
ok "the reports: a red preflight and a job that was red before the builds are reported, a build that was not asked for, a private repository, a branch and a cancelled run are not (REPORT-MARK)"

# --- the action: rpm and deb run in the build's container, which lacks gh, createrepo_c and dpkg-scanpackages (TOOLS-MARK) ---
act_check() { # <action.yml>: 0 when the tools step precedes the run step for rpm and deb
  python3 -I - "$1" <<'PY'
import sys, yaml
st = yaml.safe_load(open(sys.argv[1]))["runs"]["steps"]
run = [i for i, x in enumerate(st) if x.get("id") == "run"][0]
tools = [x for x in st[:run] if "gh" in x.get("run", "") and "createrepo_c" in x.get("run", "") and "dpkg-dev" in x.get("run", "")]
assert tools, "no step installs gh, createrepo_c and dpkg-dev before the set is read"
assert "inputs.mode == 'rpm'" in tools[0]["if"] and "inputs.mode == 'deb'" in tools[0]["if"], "the tools step does not run for rpm and deb"
assert "dnf install" in tools[0]["run"] and "apt-get install" in tools[0]["run"], "the tools step does not install on Fedora and Debian"
PY
}
# RELEASE-SET-MARK: the versions released with the tag travel in the set, judged like its files, and stay for the floor steps
listset() { # <files dir or empty> <the list as packed>: SHA256SUMS holds the list 'plugin-t 0.30.0'
  reset; local d=$GHSTATE/devel%v0.40.0-deps; mkdir -p "$d" "$work/ls"; touch "$d/.draft"; rm -rf "$work/ls"; mkdir -p "$work/ls"
  [ -z "$1" ] || cp "$1"/*.rpm "$work/ls/"
  echo 'plugin-t 0.30.0' > "$work/ls/RELEASE-SET"
  (cd "$work/ls" && sha256sum -- * > "$d/SHA256SUMS" && echo "$2" > RELEASE-SET && tar -cf "$d/deps.tar" -- *)
}
rm -f "$work/etc/yum.repos.d/omx-deps.repo"
listset "$work/r40" 'plugin-t 0.30.0'
ds rpm devel/v0.40.0-deps 45 x86_64 || fail "a set with a RELEASE-SET was refused: $(cat "$work/msg")"
[ "$(cat "$work/deps/RELEASE-SET" 2>/dev/null)" = 'plugin-t 0.30.0' ] && [ -e "$work/etc/yum.repos.d/omx-deps.repo" ] || fail "RELEASE-SET is not beside the configured set"
rm -f "$work/etc/yum.repos.d/omx-deps.repo"
listset "$work/r40" 'plugin-t 9.9.9'
ds rpm devel/v0.40.0-deps 45 x86_64 && fail "a changed RELEASE-SET was accepted"
grep -q 'RELEASE-SET does not match' "$work/msg" && [ ! -e "$work/etc/yum.repos.d/omx-deps.repo" ] && [ ! -e "$work/deps/RELEASE-SET" ] || fail "a changed RELEASE-SET was not refused by name: $(cat "$work/msg")"
for k in "rpm 45 aarch64" "deb trixie amd64"; do
  listset '' 'plugin-t 0.30.0'
  # shellcheck disable=SC2086 # the cell's three words
  ds ${k%% *} devel/v0.40.0-deps ${k#* } || fail "a set of a RELEASE-SET alone was refused for $k: $(cat "$work/msg")"
  [ -s "$work/deps/RELEASE-SET" ] && grep -q 'no repository configured' "$work/msg" || fail "a RELEASE-SET alone was not kept for $k: $(cat "$work/msg")"
done
[ ! -e "$work/etc/yum.repos.d/omx-deps.repo" ] && [ ! -e "$work/etc/apt/sources.list.d/omx-deps.list" ] || fail "a RELEASE-SET alone configured a repository"
mkset "$work/r40"; ds rpm devel/v0.40.0-deps 44 x86_64 && fail "a set with no file for the cell and no RELEASE-SET was accepted"
ok "deps-set: RELEASE-SET is judged by SHA256SUMS and kept for the floor steps, alone or beside packages (RELEASE-SET-MARK)"
act_check "$deps/action.yml" >/dev/null 2>&1 || { act_check "$deps/action.yml"; fail "devel-deps: the tools step (TOOLS-MARK)"; }
ok "devel-deps: rpm and deb install gh and the repository tool in the build's container before reading the set (TOOLS-MARK)"

# --- sabotage: each guard removed goes red ---
sab() { # <name> <file> <sed expression> <command that must now go wrong>
  cp "$2" "$work/sab"; sed -i "$3" "$work/sab"; ! cmp -s "$2" "$work/sab" || fail "sabotage $1 changed nothing"
}
sab RELEASE-SET-MARK "$deps/deps-set.sh" 's/ RELEASE-SET); else pats/); else pats/'
listset "$work/r40" 'plugin-t 0.30.0'; DEPS=$work/sab ds rpm devel/v0.40.0-deps 45 x86_64; [ ! -e "$work/deps/RELEASE-SET" ] || fail "SABOTAGE RELEASE-SET-MARK: the list still came out"
sab RELEASE-SET-SUMS "$deps/deps-set.sh" 's/ "${list\[@\]}"; do  # SUMS-MARK/; do  # SUMS-MARK/'
listset "$work/r40" 'plugin-t 9.9.9'; DEPS=$work/sab ds rpm devel/v0.40.0-deps 45 x86_64 || fail "SABOTAGE RELEASE-SET-SUMS: a changed list is still refused"
sab VERSION-MARK "$act/attach.sh" '/VERSION-MARK/s/^/: #/'
reset; ATTACH=$work/sab at rpm "$work/r39" v0.40.0 && [ -n "$(asset_list v0.40.0)" ] || fail "SABOTAGE VERSION-MARK: still refused"
# shellcheck disable=SC2016 # the sed expression names the script's own $keyid
sab SIGNED-MARK "$act/attach.sh" 's/| grep -qi "Key ID $keyid"/| cat >\/dev\/null/'
reset; ATTACH=$work/sab at rpm "$work/r40u" v0.40.0 && [ -n "$(asset_list v0.40.0)" ] || fail "SABOTAGE SIGNED-MARK: still refused"
sab WHOLE-MARK "$act/attach.sh" 's/exit 0; }  # WHOLE-MARK/:; }  # WHOLE-MARK/'
reset; ATTACH=$work/sab at rpm "$work/r40" v0.40.0 || true; [ ! -e "$GHSTATE/devel%v0.40.0/.draft" ] || fail "SABOTAGE WHOLE-MARK: still a draft"
sab SUMS-MARK "$deps/deps-set.sh" 's/END { exit !(found \&\& ok) }/END { exit 0 }/'
debset() { reset; local d=$GHSTATE/devel%v0.40.0-deps s=$work/debsrc; mkdir -p "$d" "$s"; printf 'Package: omx-t\n' > "$s/omx-t_0.40.0-1_trixie_amd64.deb"
  (cd "$s" && sha256sum -- *.deb > "$d/SHA256SUMS"); printf 'x' >> "$s/omx-t_0.40.0-1_trixie_amd64.deb"; (cd "$s" && tar -cf "$d/deps.tar" -- *.deb); }
debset; ds deb devel/v0.40.0-deps trixie amd64 && fail "a tampered deb was configured"
debset; DEPS=$work/sab ds deb devel/v0.40.0-deps trixie amd64 || fail "SABOTAGE SUMS-MARK: still refused: $(cat "$work/msg")"
# shellcheck disable=SC2016 # the sed expression names the script's own $d
sab EMPTY-SET-MARK "$deps/deps-set.sh" 's/ \&\& \[ -z "\$(tar -tf "\$d\/deps.tar" 2>\/dev\/null)" \]; then/; then/'
r40rpm=("$work"/r40/*.rpm); emptyset "${r40rpm[0]}"; DEPS=$work/sab ds rpm devel/v0.40.0-deps 45 x86_64 || fail "SABOTAGE EMPTY-SET-MARK: a set holding a file with no checksum line is still refused"
sab EMPTY-SET-MARK-off "$deps/deps-set.sh" 's/^if ! grep -qvE .*; then$/if false; then/'
emptyset ''; DEPS=$work/sab ds rpm devel/v0.40.0-deps 45 x86_64 && fail "SABOTAGE EMPTY-SET-MARK-off: the empty set still passes"
python3 -I - "$deps/action.yml" "$work/sab-act.yml" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1])); d["runs"]["steps"] = [x for x in d["runs"]["steps"] if "createrepo_c" not in x.get("run", "")]
yaml.safe_dump(d, open(sys.argv[2], "w"))
PY
act_check "$work/sab-act.yml" >/dev/null 2>&1 && fail "SABOTAGE TOOLS-MARK: an action without the tools step passed"
cp "$root/.github/workflows/build-rpm.yml" "$work/sab.yml"; sed -i "s/ \&\& needs.build.result == 'success' \&\& inputs.publish \&\& github.event_name == 'push' \&\& startsWith(github.ref, 'refs\/tags\/v')/ \&\& inputs.publish/" "$work/sab.yml"
! cmp -s "$root/.github/workflows/build-rpm.yml" "$work/sab.yml" || fail "sabotage build-green changed nothing"
wf_check "$work/sab.yml" >/dev/null 2>&1 && fail "SABOTAGE build-green: a prerelease without the whole build green passed"
cp "$root/.github/workflows/build-deb.yml" "$work/sab.yml"; sed -i '/^  report:$/,/^    steps:/s/    if: \${{ !cancelled() \&\& /    if: ${{ /' "$work/sab.yml"
! cmp -s "$root/.github/workflows/build-deb.yml" "$work/sab.yml" || fail "sabotage report-not-cancelled changed nothing"
wf_check "$work/sab.yml" >/dev/null 2>&1 && fail "SABOTAGE report-not-cancelled: a report that a red build skips passed"
cp "$root/.github/workflows/build-deb.yml" "$work/sab.yml"; sed -i "/^  report:\$/,/^    steps:/s/ needs.preflight.result != 'skipped' \&\& (needs.preflight.result != 'success' || / needs.preflight.result == 'success' \&\& (/" "$work/sab.yml"
! cmp -s "$root/.github/workflows/build-deb.yml" "$work/sab.yml" || fail "sabotage red-preflight changed nothing"
report_when "$work/sab.yml" >/dev/null 2>&1 && fail "SABOTAGE REPORT-MARK: a red preflight that nobody reports passed"
sed "s/ \&\& (contains(fromJSON(inputs.needs).*$/ }}/" "$root/.github/workflows/release-stopped.yml" > "$work/sab-stopped.yml"
! cmp -s "$root/.github/workflows/release-stopped.yml" "$work/sab-stopped.yml" || fail "sabotage no-red-job changed nothing"
report_when "$work/sab-stopped.yml" >/dev/null 2>&1 && fail "SABOTAGE REPORT-MARK: a report after a green release passed"
ok "sabotage: VERSION-MARK, SIGNED-MARK, WHOLE-MARK, SUMS-MARK, EMPTY-SET-MARK (both ways), TOOLS-MARK, REPORT-MARK and the build-green condition each removed go red"
