#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# A merge to devel publishes its build into the ONE devel channel, devel/rolling, the moment it is built (owner ruling
# 2026-12-08: "publish the packages to the internal repo when they are created, so we find the errors immediately").
# The seed (promote-wave into devel/rolling) only REPORTS what devel has that devel/rolling lacks. On a stub channel
# holding a real tree, a staging tree and a wave's devel tree, through the steps of publish-rpms / publish-debs as a
# merge to devel runs them (channel-level devel/rolling, republish-served true). Proves:
#   1. the build lands under devel/rolling/<kind>, signed, its metadata naming the file; every other file of the channel
#      (rpm/, deb/, staging/, the wave's devel tree, the site) is byte-identical and git sees no change outside it;
#   2. the same build published again is a no-op for the package: the served file keeps its bytes;
#   3. ANOTHER build under the same name (same NEVRA / deb version, other payload) REPUBLISHES it in devel/rolling
#      (owner 2026-12-08: never refused there): the served file is the new build, the metadata checksum moved so a
#      client refetches, and nothing outside devel/rolling changed;
#   4. a clean client reading devel/rolling alone installs the name and gets the NEW payload;
#   5. republish-served aimed at staging or the channel root is refused before anything is placed: nothing reaches
#      staging or production from this path;
#   6. the preflight of a merge to devel judges devel/rolling ALONE (already-served.sh ONLY_TREE): a version staging or
#      the root serves but devel/rolling lacks is built and published, never skipped as "published already";
#   7. promote-wave into devel/rolling reports the drift (each path the wave holds that devel/rolling lacks, or holds
#      with other bytes), writes nothing and exits 0: a report, never a gate.
# Sabotage: drop the republish in publish-tree.sh (REPUBLISH_SERVED read as nothing) and arm 3 goes red.
# Runs as root in a throwaway Fedora (rpm) or Debian (deb) container: the client arm writes /etc.
#
#   publish-on-build.sh rpm|deb     NEW_ID names a signing key of the keyring; without it a throwaway key is made
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
root=$here/..
actions=$root/.github/actions
kind=${1:?usage: publish-on-build.sh rpm|deb}
[ "$(id -u)" = 0 ] || { echo "publish-on-build.sh writes /etc of a throwaway container: run it as root there" >&2; exit 2; }
work=$(mktemp -d)
chmod 755 "$work"
fail() { echo "FAIL: $*" >&2; exit 1; }
ok() { echo "ok   $*"; }
if [ -z "${NEW_ID:-}" ]; then
    export GNUPGHOME=$work/gnupg; mkdir -m 700 "$GNUPGHOME"
    gpg --batch --quiet --passphrase '' --quick-gen-key 'Rolling Test <rolling@example.org>' ed25519 sign 1y
    NEW_ID=$(gpg --with-colons --fingerprint rolling@example.org | awk -F: '/^fpr:/ {print $10; exit}')
fi
export PINNED_FINGERPRINTS=$work/pinned.txt
printf '%s packages throwaway\n' "$NEW_ID" > "$PINNED_FINGERPRINTS"
mkdir "$work/no-committed"; export SERVED_KEYS_DIR=$work/no-committed
one=$("$actions/publish-rpms/channel-level.sh" devel)
[ "$one" = devel/rolling ] || fail "the one devel channel is $one"

ws=$work/ws; ch=$ws/build/channel
mkdir -p "$ch/rpm" "$ch/deb" "$ch/docs"
echo '<html>site</html>' > "$ch/index.html"; echo 'manual' > "$ch/docs/index.html"
outside_sum() { (cd "$ch" && find . \( -path "./$one" -o -path ./.git \) -prune -o -type f -print0 | sort -z | xargs -0 sha256sum); }
step() { # <action.yml> <name pattern> <out>
    python3 -I - "$@" <<'PY'
import re, sys, yaml
path, pat, out = sys.argv[1:4]
steps = yaml.safe_load(open(path))["runs"]["steps"]
hit = [s for s in steps if re.search(pat, s.get("name", ""))]
assert len(hit) == 1, f"{path}: {len(hit)} steps match {pat!r}"
open(out, "w").write(hit[0]["run"])
PY
}
envfile() { [ -f "$1" ] || return 0; while IFS= read -r l; do export "${l?}"; done < "$1"; }

case $kind in
rpm)
    mkpkg() { # <name> <version> <release> <payload> <out dir>
        local d=$work/rb-$1-$2-$3-$4
        mkdir -p "$d" "$5"
        printf '%s\n' "Name: $1" "Version: $2" "Release: $3" 'Summary: t' 'License: MIT' 'BuildArch: noarch' '%description' 't' \
            '%install' "mkdir -p %{buildroot}/usr/share/$1" "echo $4 > %{buildroot}/usr/share/$1/payload" '%files' "/usr/share/$1/payload" > "$d/p.spec"
        rpmbuild -bb --quiet --define "_topdir $d" "$d/p.spec" >/dev/null 2>&1 || fail "rpmbuild $1 $2 $4"
        cp "$(find "$d/RPMS" -name '*.rpm')" "$5/"
    }
    mkpkg omx-lib 3.13.0 1.fc45 real "$work/real"
    mkpkg omx-lib 3.14.0 1.fc45 staged "$work/staged"
    mkpkg omx-lib 3.15.0 1.fc45 wave "$work/wave"
    mkpkg omx-wave-only 1.0.0 1.fc45 wave "$work/wave"
    mkpkg omx-lib 3.16.0 1.fc45 first "$work/b1"
    mkpkg omx-lib 3.16.0 1.fc45 second "$work/b2"
    file=fedora/45/noarch/omx-lib-3.16.0-1.fc45.noarch.rpm
    pt=$actions/publish-rpms/publish-tree.sh
    "$pt" "$ch/rpm" "$work/real" "$NEW_ID" >/dev/null
    REPO_FILE=$root/packaging/staging/openmixer-staging.repo MATRIX_SET=quick "$pt" "$ch/staging/rpm" "$work/staged" "$NEW_ID" >/dev/null
    REPO_FILE=$("$actions/publish-rpms/channel-level.sh" repo-file devel/wave-x "$work/repo-x") MATRIX_SET=quick "$pt" "$ch/devel/wave-x/rpm" "$work/wave" "$NEW_ID" >/dev/null
    dirvar=RPM_DIR skel=RELEASES sk=45
    ;;
deb)
    mkdeb() { # <name> <version> <payload> <out dir>
        local d=$work/db-$1-$2-$3
        mkdir -p "$d/DEBIAN" "$d/usr/share/$1" "$4/trixie"
        printf '%s\n' "Package: $1" "Version: $2" 'Architecture: all' 'Maintainer: t <t@example.org>' 'Description: t' > "$d/DEBIAN/control"
        echo "$3" > "$d/usr/share/$1/payload"
        dpkg-deb --root-owner-group -b "$d" "$4/trixie/$1_$2_all.deb" >/dev/null
    }
    mkdeb omx-lib 3.13.0 real "$work/real"
    mkdeb omx-lib 3.14.0 staged "$work/staged"
    mkdeb omx-lib 3.15.0 wave "$work/wave"
    mkdeb omx-wave-only 1.0.0 wave "$work/wave"
    mkdeb omx-lib 3.16.0 first "$work/b1"
    mkdeb omx-lib 3.16.0 second "$work/b2"
    file=debian/trixie/all/omx-lib_3.16.0_all.deb
    pt=$actions/publish-debs/publish-tree.sh
    "$pt" "$ch/deb" "$work/real" "$NEW_ID" >/dev/null
    LABEL=OpenMixer-Staging MATRIX_SET=quick "$pt" "$ch/staging/deb" "$work/staged" "$NEW_ID" >/dev/null
    LABEL=OpenMixer-Devel MATRIX_SET=quick "$pt" "$ch/devel/wave-x/deb" "$work/wave" "$NEW_ID" >/dev/null
    dirvar=DEB_DIR skel=SUITES sk=trixie
    ;;
*) fail "rpm or deb, not $kind" ;;
esac
(cd "$ch" && git init -q && git add -A && git -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false commit -qm channel)
outside_sum > "$work/outside.before"
t=$ch/$one/$kind

act=$actions/publish-${kind}s/action.yml
step "$act" '^Prove the packages are there' "$work/first.sh"
step "$act" '^Assemble the tree' "$work/assemble.sh"
publish() { # <build dir> <log>: the merge to devel's publish, through the action's own steps
    : > "$work/env"; : > "$work/out"
    (cd "$ws" && env GITHUB_ACTION_PATH="$actions/publish-${kind}s" GITHUB_ENV="$work/env" GITHUB_OUTPUT="$work/out" RUNNER_TEMP="$work/runner" \
        "$dirvar=$1" STAGING=true LEVEL="$one" REPUBLISH_SERVED_IN=true "$skel=$sk" bash -e "$work/first.sh" >/dev/null) || fail "the first step refused devel/rolling"
    grep -qx "REPUBLISH_SERVED=true" "$work/env" || fail "the first step does not hand republish-served to the tree script: $(cat "$work/env")"
    (
        envfile "$work/env"
        if [ "$kind" = rpm ]; then
            cd "$ws" && GITHUB_ACTION_PATH=$actions/publish-rpms RPM_DIR=$1 SIGN=true OPENMIXER_GPG_KEY_ID=$NEW_ID MATRIX_SET=quick bash -e "$work/assemble.sh"
        else
            cd "$ws" && GITHUB_ACTION_PATH=$actions/publish-debs DEB_DIR=$1 SIGN=true OPENMIXER_GPG_KEY_ID=$NEW_ID MATRIX_SET=quick \
                REQUIRES='' CHANGELOGS_URL=https://www.openmixer.org/$one/deb/changelogs bash -e "$work/assemble.sh"
        fi
    ) > "$2" 2>&1
}
meta() { # the checksum of the metadata a client fetches first for the file's directory or suite
    if [ "$kind" = rpm ]; then sha256sum < "$t/$(dirname "$file")/repodata/repomd.xml"; else sha256sum < "$t/debian/trixie/InRelease"; fi
}
listed() { # the metadata names the file
    if [ "$kind" = rpm ]; then
        local d p; d=$t/$(dirname "$file")
        p=$(sed -n 's/.*<location href="\(repodata\/[^"]*primary\.xml[^"]*\)".*/\1/p' "$d/repodata/repomd.xml" | head -1)
        case $p in *.zst) zstd -dcq "$d/$p" ;; *.gz) gzip -dc "$d/$p" ;; *.xz) xz -dc "$d/$p" ;; *) cat "$d/$p" ;; esac | grep -c "href=\"$(basename "$file")\""
    else
        grep -cx "Filename: ./all/$(basename "$file")" "$t/debian/trixie/Packages"
    fi
}
outside_same() {
    outside_sum | cmp -s - "$work/outside.before" || fail "$1: files outside $one changed: $(outside_sum | diff "$work/outside.before" - | head)"
    [ -z "$(cd "$ch" && git status --porcelain --untracked-files=all -- . ":(exclude)$one")" ] || fail "$1: git sees changes outside $one"
}
payload_of() { # <package file>: its payload line
    local x; x=$(mktemp -d)
    if [ "$kind" = rpm ]; then (cd "$x" && rpm2cpio "$1" | cpio -idm --quiet); else dpkg-deb -x "$1" "$x"; fi
    cat "$x/usr/share/omx-lib/payload"; rm -rf "$x"
}

# ---- 1. the merge's build lands in devel/rolling, signed and indexed, and nowhere else
publish "$work/b1" "$work/p1.log" || { cat "$work/p1.log"; fail "the publish of the merge's build into $one failed"; }
[ -f "$t/$file" ] || fail "the build is not at $one/$kind/$file: $(cd "$ch" && find devel -type f -name '*omx-lib*')"
if [ "$kind" = rpm ]; then
    rpm -qpi "$t/$file" 2>/dev/null | grep -E '^Signature *:' | grep -qiv '(none)' || fail "the build in $one is not signed"
    [ -s "$t/$(dirname "$file")/repodata/repomd.xml.asc" ] || fail "the metadata of $one is not signed"
else
    [ -s "$t/debian/trixie/InRelease" ] || fail "the index of $one is not signed"
fi
[ "$(listed)" = 1 ] || fail "the metadata of $one does not list $(basename "$file") once"
[ "$(payload_of "$t/$file")" = first ] || fail "the served build is not the merge's"
outside_same "the publish"
ok "$kind: a merge's build lands in $one alone, signed, listed by its metadata; staging, the root and the wave are untouched"
(cd "$ch" && git add -A && git -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false commit -qm b1)

# ---- 2. the same build again: the package keeps its bytes
before=$(sha256sum < "$t/$file")
publish "$work/b1" "$work/p2.log" || { cat "$work/p2.log"; fail "publishing the same build again failed"; }
[ "$(sha256sum < "$t/$file")" = "$before" ] || fail "the same build published again changed the served file"
[ "$(listed)" = 1 ] || fail "after the same build again the metadata does not list the file once"
outside_same "the same build again"
ok "$kind: the same build published again leaves the served package byte for byte"

# ---- 3. another build under the same name REPUBLISHES it in devel/rolling
m1=$(meta)
publish "$work/b2" "$work/p3.log" || { cat "$work/p3.log"; fail "another build of the same NEVRA was refused in $one (owner 2026-12-08: devel/rolling republishes)"; }
[ "$(payload_of "$t/$file")" = second ] || { cat "$work/p3.log"; fail "another build of the same NEVRA did not replace the served one in $one"; }
[ "$(meta)" != "$m1" ] || fail "the republish left the metadata checksum unchanged: a client would keep the old bytes"
[ "$(listed)" = 1 ] || fail "after the republish the metadata does not list the file once"
grep -q "republished" "$work/p3.log" || fail "the republish is not said: $(cat "$work/p3.log")"
outside_same "the republish"
ok "$kind: another build of the same name republishes it in $one, the metadata checksum moves, nothing else changes"
(cd "$ch" && git add -A && git -c user.name=t -c user.email=t@example.org -c commit.gpgsign=false commit -qm b2)

# ---- 4. a clean client reading devel/rolling alone installs it and gets the new payload
base=file://$ch
if [ "$kind" = rpm ]; then
    rpm -e --nodeps omx-lib >/dev/null 2>&1 || true
    install -D -m 644 "$t/RPM-GPG-KEY-openmixer" /etc/pki/rpm-gpg/RPM-GPG-KEY-openmixer
    rpm --import /etc/pki/rpm-gpg/RPM-GPG-KEY-openmixer
    printf '%s\n' '[omx-rolling]' 'name=rolling' "baseurl=$base/$one/rpm/fedora/45/noarch/" 'gpgcheck=1' 'repo_gpgcheck=1' \
        'gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-openmixer' > /etc/yum.repos.d/omx-rolling.repo
    dnf -q -y --disablerepo='*' --enablerepo=omx-rolling --setopt=skip_if_unavailable=False install omx-lib-3.16.0 >/dev/null || fail "dnf install from $one failed"
    rm -f /etc/yum.repos.d/omx-rolling.repo
else
    dpkg -P omx-lib >/dev/null 2>&1 || true
    install -D -m 644 "$t/openmixer.asc" /usr/share/keyrings/omx-rolling.asc
    # devel/rolling ALONE: a source list of its own, so sources an earlier test of the job left (their channels gone) are
    # never read
    mkdir -p "$work/apt-parts"
    printf '%s\n' 'Types: deb' "URIs: $base/$one/deb/debian/trixie/" 'Suites: ./' 'Signed-By: /usr/share/keyrings/omx-rolling.asc' \
        > "$work/apt-parts/omx-rolling.sources"
    only=(-o Dir::Etc::sourcelist=/dev/null -o Dir::Etc::sourceparts="$work/apt-parts")
    apt-get update -qq -o APT::Update::Error-Mode=any "${only[@]}" >/dev/null || fail "apt update of $one failed"
    apt-get install -y -qq "${only[@]}" omx-lib=3.16.0 >/dev/null || fail "apt install from $one failed"
fi
[ "$(cat /usr/share/omx-lib/payload)" = second ] || fail "the client installed the old build: $(cat /usr/share/omx-lib/payload)"
ok "$kind: a clean client reading $one alone installs omx-lib 3.16.0 and gets the republished payload"

# ---- 5. republish-served aimed at staging or the root is refused before anything is placed
for lvl in staging root; do
    cp -a "$ch" "$work/guard"
    if [ "$lvl" = staging ]; then dest=$work/guard/staging/$kind; else dest=$work/guard/$kind; fi
    if REPUBLISH_SERVED=true "$pt" "$dest" "$work/b1" "$NEW_ID" > "$work/g.log" 2>&1; then fail "republish-served into $lvl was taken"; fi
    grep -qF "$one" "$work/g.log" || fail "the refusal of republish-served into $lvl does not name $one: $(cat "$work/g.log")"
    diff -r "$ch" "$work/guard" >/dev/null 2>&1 || fail "the refused republish into $lvl changed the channel"
    rm -rf "$work/guard"
done
ok "$kind: republish-served into staging or the root is refused, naming $one: nothing reaches staging or production from this path"

# ---- 6. the preflight of a merge to devel judges devel/rolling alone
as=$actions/release-preflight/already-served.sh
paths=$(cd "$ch" && find . -name "*.$kind" | sed 's|^\./||')
rc=0; ONLY_TREE=true DEVEL_TREE=$one ON_SERVED=notice "$as" v3.14.0 omx-lib <<< "$paths" >/dev/null || rc=$?
[ "$rc" = 0 ] || fail "a version staging serves and $one lacks was judged published (rc $rc): the merge would never reach $one"
rc=0; ONLY_TREE=true DEVEL_TREE=$one ON_SERVED=notice "$as" v3.16.0 omx-lib <<< "$paths" >/dev/null || rc=$?
[ "$rc" = 3 ] || fail "a version $one serves was not judged published (rc $rc)"
python3 -I - "$actions/release-preflight/action.yml" <<'PY' || fail "the preflight of a merge to devel does not judge devel/rolling alone"
import sys, yaml
steps = yaml.safe_load(open(sys.argv[1]))["runs"]["steps"]
run = "\n".join(s.get("run", "") for s in steps)
devel = run.split("a merge to devel is judged first", 1)[1].split('elif [ -n "${STAGED_VERSION', 1)[0]
assert "ONLY_TREE=true" in devel and "already-served.sh" in devel, "no ONLY_TREE=true judgement"
assert "STAGING=true ON_SERVED" not in devel, "staging still judged"
PY
ok "$kind: a merge to devel is judged against $one alone: what staging serves and $one lacks is published"

# ---- 7. the seed into devel/rolling reports drift and writes nothing
cp -a "$ch" "$work/seed"
out=$(PROMOTE_TO=$one SKELETON=$sk "$actions/promote-wave/promote-wave.sh" "$kind" "$work/seed" wave-x "$NEW_ID" 2>&1) || fail "the seed into $one is a gate: $out"
grep -q "drift" <<< "$out" || fail "the seed does not report drift: $out"
grep -q "omx-wave-only" <<< "$out" || fail "the drift report does not name what $one lacks: $out"
diff -r "$ch" "$work/seed" >/dev/null 2>&1 || fail "the seed into $one wrote the channel"
ok "$kind: promote-wave into $one reports the drift (names omx-wave-only), writes nothing, exits 0"

rm -rf "$work"
echo "publish-on-build $kind: all passed"
