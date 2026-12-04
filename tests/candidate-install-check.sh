#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
#
# tests/candidate-install-check.sh — the install check of a staged run ("Install the staged build of this commit from the
# staging channel", build-rpm.yml and build-deb.yml) takes a wave line's candidate (#395) as the REAL package of its own
# head, and nothing else. A candidate builds the real version (no .git/+git stamp in its name) and its publish records
# <tree>/built/<name>/<version>.commit = the candidate, so the check requires:
#   the version the preflight read from the tree (candidate-version, the tree-version the build read, never a literal);
#   no snapshot stamp;
#   the wave tree's build record of that version naming THIS candidate: a record another head of the same version left
#   (the n28 plugin-qualify case: c3482c6 recorded, 374884b checked) is refused, and so is a missing record.
# A snapshot (no candidate, no devel version) is still checked by the commit in its release, and a merge to devel by its
# version alone. Each step's own text runs (tests/run_step.py) over stub dnf/rpm/apt-get/apt-cache/dpkg-query/curl, the
# channel a scratch tree the curl stub serves.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
t=$(mktemp -d)
trap 'rm -rf "$t"' EXIT
fail() { echo "candidate-install-check test: FAIL $*"; exit 1; }
step=$root/tests/run_step.py
want='name=Install the staged build of this commit from the staging channel'
python3 -I "$step" "$root" "$root/.github/workflows/build-rpm.yml" verify "$want" "$t/rpm.sh"
python3 -I "$step" "$root" "$root/.github/workflows/build-deb.yml" verify "$want" "$t/deb.sh"

# ---- 1. the step's env reads the candidate and its version from the run, the version from the tree-version the build
#      read: inputs.candidate, the preflight's candidate-version, itself steps.devel.outputs.version for a candidate alone
python3 -I - "$root" <<'PY' || fail "the install checks do not read the candidate and the version its tree packages"
import sys, yaml
for kind in ("rpm", "deb"):
    w = yaml.safe_load(open(f"{sys.argv[1]}/.github/workflows/build-{kind}.yml"))
    pre = w["jobs"]["preflight"]["outputs"]["candidate-version"]
    assert pre == "${{ inputs.candidate != '' && steps.devel.outputs.version || '' }}", (kind, pre)
    [s] = [s for s in w["jobs"]["verify"]["steps"] if s.get("name") == "Install the staged build of this commit from the staging channel"]
    env = s["env"]
    assert env["CANDIDATE"] == "${{ inputs.candidate }}", (kind, env)
    assert env["CANDIDATE_VERSION"] == "${{ needs.preflight.outputs.candidate-version }}", (kind, env)
    if kind == "rpm":
        assert env["REPOS_DIR"] == "/etc/yum.repos.d", env
    else:
        assert env["URL"] == "${{ inputs.base-url }}/${{ needs.preflight.outputs.devel-channel || 'staging' }}/deb", env
        assert env["DEVEL_CHANNEL"] == "${{ needs.preflight.outputs.devel-channel }}", env
    # the record the check reads is the one the publish writes: built-commit = the candidate
    pub = [p for p in w["jobs"]["publish"]["steps"] if "built-commit" in (p.get("with") or {})]
    assert pub and all(p["with"]["built-commit"].endswith("|| inputs.candidate }}") for p in pub), (kind, pub)
PY
echo "candidate-install-check test: both checks read inputs.candidate, the preflight's candidate-version and the wave tree's record: ok"

# ---- stubs: the channel holds what the case says; curl serves $TREE as https://www.openmixer.org
mkdir -p "$t/bin"
cat > "$t/bin/dnf" <<'STUB'
#!/bin/bash
case $1 in
  repoquery) echo "$FROM_REPO" ;;
esac
exit 0
STUB
cat > "$t/bin/rpm" <<'STUB'
#!/bin/bash
case "$*" in *RELEASE*) printf '%s' "$RPM_RELEASE" ;; *VERSION*) printf '%s' "$RPM_VERSION" ;; esac
STUB
cat > "$t/bin/curl" <<'STUB'
#!/bin/bash
for a in "$@"; do case $a in https://www.openmixer.org/*) u=${a#https://www.openmixer.org/} ;; esac; done
[ -f "$TREE/$u" ] || { echo "curl: (22) The requested URL returned error: 404" >&2; exit 22; }
cat "$TREE/$u"
STUB
cat > "$t/bin/apt-cache" <<'STUB'
#!/bin/bash
[ "$1" = policy ] && printf '%s:\n  Installed: (none)\n  Candidate: %s\n' "$2" "$DEB_CAND"
exit 0
STUB
cat > "$t/bin/apt-get" <<'STUB'
#!/bin/bash
[ "$1" = update ] && exit 0
echo "$*" >> "$STATE/apt.log"
STUB
# shellcheck disable=SC2016 # the stub's own text
printf '#!/bin/bash\necho "$4 installed"\n' > "$t/bin/dpkg-query"
printf '#!/bin/bash\nexit 0\n' > "$t/bin/sleep"
chmod +x "$t/bin/"*

wave=devel/devel-wave-2026-12-03-n28
mine=374884bcd0287e0e8552e0e15bcfd9415ab90000
other=c3482c6a0b1d2e3f405162738495a6b7c8d9e0f1
tree=$t/tree
record() { # record <kind> <commit or ->: the wave tree's build record of plugin-qualify 0.23.7
    rm -rf "$tree/$wave/$1/built"
    [ "$2" = - ] && return
    mkdir -p "$tree/$wave/$1/built/plugin-qualify"; printf '%s\n' "$2" > "$tree/$wave/$1/built/plugin-qualify/0.23.7.commit"
}
run() { # run <kind> <env assignment>... -> the step's exit status; its output in $t/out
    local kind=$1; shift
    rm -rf "$t/state"; mkdir -p "$t/state"
    env PATH="$t/bin:$PATH" STATE="$t/state" TREE="$tree" NAME=plugin-qualify BINARIES=plugin-qualify \
        BASE_URL=https://www.openmixer.org SUITE=trixie GITHUB_SHA=$mine DEVEL_VERSION= CANDIDATE= CANDIDATE_VERSION= \
        "$@" bash "$t/$kind.sh" > "$t/out" 2>&1
}
ok() { local label=$1; shift; run "$@" || { cat "$t/out"; fail "$label: refused"; }; echo "candidate-install-check test: $label — taken"; }
no() { # no <label> <message the refusal names> <run args>...
    local label=$1 says=$2; shift 2
    run "$@" && { cat "$t/out"; fail "$label: taken"; }
    [ -z "$says" ] || grep -qF -- "$says" "$t/out" || { cat "$t/out"; fail "$label: refused without naming '$says'"; }
    echo "candidate-install-check test: $label — refused"
}

# ---- 2. rpm: the repository files are the channel's own templates, as add-openmixer renders them (the wave's devel
#      tree, and staging with no wave); the record is read from the tree of the repository the package came from
mkdir -p "$t/repos" "$t/staging-repos"
sed "s|@WAVE@|${wave#devel/}|g" "$root/packaging/devel/openmixer-devel.repo.in" > "$t/repos/openmixer-devel.repo"
cp "$root/packaging/staging/openmixer-staging.repo" "$t/staging-repos/"
grep -q "^baseurl=https://www.openmixer.org/$wave/rpm/fedora/" "$t/repos/openmixer-devel.repo" ||
    fail "packaging/devel/openmixer-devel.repo.in no longer serves the wave tree at https://www.openmixer.org/$wave/rpm/fedora/"
R=(rpm FROM=openmixer-devel FROM_REPO=openmixer-devel-noarch "REPOS_DIR=$t/repos")
C=("CANDIDATE=$mine" CANDIDATE_VERSION=0.23.7)
record rpm "$mine"
ok "rpm: the candidate's real 0.23.7-1.fc45, recorded as its build" "${R[@]}" "${C[@]}" RPM_VERSION=0.23.7 RPM_RELEASE=1.fc45
record rpm "$other"
no "rpm: the same version recorded by another head (c3482c6)" "is the build of $other, not of the candidate $mine" \
    "${R[@]}" "${C[@]}" RPM_VERSION=0.23.7 RPM_RELEASE=1.fc45
record rpm -
no "rpm: no build record" "no build record at" "${R[@]}" "${C[@]}" RPM_VERSION=0.23.7 RPM_RELEASE=1.fc45
record rpm "$mine"
no "rpm: another version than the tree's" "is not the real 0.23.7" "${R[@]}" "${C[@]}" RPM_VERSION=0.23.6 RPM_RELEASE=1.fc45
no "rpm: a snapshot of the candidate" "is not the real 0.23.7" "${R[@]}" "${C[@]}" RPM_VERSION=0.23.7 \
    "RPM_RELEASE=1.git1764000000.${mine:0:9}.fc45"
no "rpm: a candidate whose preflight read no version" "has no version" "${R[@]}" CANDIDATE=$mine RPM_VERSION=0.23.7 RPM_RELEASE=1.fc45
no "rpm: a candidate installed from staging" "not published into a wave's devel channel" rpm FROM=openmixer-staging \
    FROM_REPO=openmixer-staging "REPOS_DIR=$t/staging-repos" "${C[@]}" RPM_VERSION=0.23.7 RPM_RELEASE=1.fc45
no "rpm: a candidate from a repository no file names" "names no channel tree" "${R[@]}" FROM_REPO=openmixer-devel-elsewhere "${C[@]}" \
    RPM_VERSION=0.23.7 RPM_RELEASE=1.fc45
# the two other runs keep their checks
ok "rpm: a staged snapshot of this commit" rpm FROM=openmixer-staging FROM_REPO=openmixer-staging RPM_VERSION=0.23.7 \
    "RPM_RELEASE=1.git1764000000.${mine:0:9}.fc45"
no "rpm: the real package for a staged snapshot" "is not the build of $mine" rpm FROM=openmixer-staging FROM_REPO=openmixer-staging \
    RPM_VERSION=0.23.7 RPM_RELEASE=1.fc45
ok "rpm: a merge to devel's real version" "${R[@]}" DEVEL_VERSION=0.23.7 RPM_VERSION=0.23.7 RPM_RELEASE=1.fc45

# ---- 3. deb
D=(deb "URL=https://www.openmixer.org/$wave/deb" "DEVEL_CHANNEL=$wave")
record deb "$mine"
ok "deb: the candidate's real 0.23.7-1, recorded as its build" "${D[@]}" "${C[@]}" DEB_CAND=0.23.7-1
grep -qx 'install -y --no-install-recommends plugin-qualify=0.23.7-1' "$t/state/apt.log" || fail "deb: the candidate's 0.23.7-1 was not pinned"
ok "deb: the candidate's real native 0.23.7" "${D[@]}" "${C[@]}" DEB_CAND=0.23.7
record deb "$other"
no "deb: the same version recorded by another head (c3482c6)" "is the build of $other, not of the candidate $mine" \
    "${D[@]}" "${C[@]}" DEB_CAND=0.23.7-1
record deb -
no "deb: no build record" "no build record at" "${D[@]}" "${C[@]}" DEB_CAND=0.23.7-1
record deb "$mine"
no "deb: a snapshot of the candidate" "which is no Debian revision of it" "${D[@]}" "${C[@]}" "DEB_CAND=0.23.7-1+git1764000000.${mine:0:9}"
no "deb: another version than the tree's" "does not install from" "${D[@]}" "${C[@]}" DEB_CAND=0.23.6-1
no "deb: a candidate whose preflight read no version" "has no version" "${D[@]}" CANDIDATE=$mine DEB_CAND=0.23.7-1
no "deb: a candidate with no wave channel" "not published into a wave's devel channel" deb URL=https://www.openmixer.org/staging/deb \
    "${C[@]}" DEB_CAND=0.23.7-1
ok "deb: a staged snapshot of this commit" deb URL=https://www.openmixer.org/staging/deb "DEB_CAND=0.23.7+git1764000000.${mine:0:9}"
# (refused before it names anything: the step's mine=$(...) of an empty short ends a bash -e step, as GitHub runs it)
no "deb: the real package for a staged snapshot" "" deb URL=https://www.openmixer.org/staging/deb DEB_CAND=0.23.7-1
ok "deb: a merge to devel's real version" "${D[@]}" DEVEL_VERSION=0.23.7 DEB_CAND=0.23.7-1

echo "candidate-install-check test: a candidate is taken as the real build of its own head only, in both kinds: ok"
