#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The records a republish stands on (docs/release-operations.md, "Republishing a version"):
#   - record-use.sh, the one writer of USE: one tab-separated line per use, append-only, the same (kind, who, exact) once,
#     refusing an unknown kind and an empty or tabbed field; used.sh, the one reader: exit 0 used quoting each line,
#     1 unused, 2 NOT MEASURED (no tree, a malformed line);
#   - sabotage: record-use.sh made to drop the exact column, the reader can no longer name the NEVRA and says NOT
#     MEASURED, so the arm that greps the NEVRA goes red;
#   - build-number.sh: one more than any level holds of the version, snapshots not counted, a native deb build 1;
#   - record-built.sh: <version>-<n>.commit per build number, <version>.commit the newest's; another commit under one
#     build number refused (a build number is built once), a record from before the build numbers is build 1's;
#   - backfill-use.sh: production's served versions become used (cells.tsv and built/ names), again adds nothing, devel
#     refused.
set -euo pipefail
root=$(cd "$(dirname "$0")/.." && pwd)
a=$root/.github/actions
tmp=$(mktemp -d); trap 'rm -rf "$tmp"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
ru=$a/record-use/record-use.sh used=$a/release-preflight/used.sh

# ---- USE: the writer and the reader
t=$tmp/ch/staging/rpm; mkdir -p "$t"
"$used" "$t" omx-dsp 0.35.0 > "$tmp/o" 2>&1 && fail "used.sh called a version with no record used"
[ "$("$used" "$t" omx-dsp 0.35.0 >/dev/null 2>&1; echo $?)" = 1 ] || fail "used.sh does not answer unused (exit 1) with no record"
[ "$("$used" "$tmp/none" omx-dsp 0.35.0 >/dev/null 2>&1; echo $?)" = 2 ] || fail "used.sh does not answer NOT MEASURED (exit 2) for a tree it cannot read"
RECORD_WHEN=2026-12-07T10:12Z "$ru" "$t" omx-dsp 0.35.0 build Open-Mixer/omx-plugins@a1b2c3d omx-dsp-devel-0.35.0-1.fc45.x86_64 https://example.org/run/1 > /dev/null
RECORD_WHEN=2026-12-07T10:13Z "$ru" "$t" omx-dsp 0.35.0 build Open-Mixer/omx-plugins@a1b2c3d omx-dsp-devel-0.35.0-1.fc45.x86_64 https://example.org/run/2 > /dev/null
[ "$(wc -l < "$t/used/omx-dsp/0.35.0.tsv")" = 1 ] || fail "the same (kind, who, exact) written twice is not one line"
LEVEL=testing "$used" "$t" omx-dsp 0.35.0 > "$tmp/o" || fail "used.sh did not answer used (exit 0) for a recorded build"
grep -qxF 'v0.35.0 is used at testing: build Open-Mixer/omx-plugins@a1b2c3d 2026-12-07T10:12Z omx-dsp-devel-0.35.0-1.fc45.x86_64 (https://example.org/run/1)' "$tmp/o" ||
    { cat "$tmp/o"; fail "used.sh does not quote the use: kind, who, when, the NEVRA and the evidence"; }
"$ru" "$t" omx-dsp 0.35.0 borrowed host:box1 x y > /dev/null 2>&1 && fail "record-use.sh took a kind it does not know"
"$ru" "$t" omx-dsp 0.35.0 install host:box1 '' y > /dev/null 2>&1 && fail "record-use.sh took an empty exact"
"$ru" "$t" omx-dsp 0.35.0 install $'host:\tmsi' x y > /dev/null 2>&1 && fail "record-use.sh took a field holding a tab"
"$ru" "$t" ../x 0.35.0 install host:box1 x y > /dev/null 2>&1 && fail "record-use.sh took a name that leaves its tree"
printf 'install\tbroken\n' >> "$t/used/omx-dsp/0.35.0.tsv"
[ "$("$used" "$t" omx-dsp 0.35.0 > "$tmp/o" 2>&1; echo $?)" = 2 ] || fail "used.sh read a malformed line as an answer, not NOT MEASURED"
grep -q 'NOT MEASURED' "$tmp/o" || fail "used.sh's malformed line is not named NOT MEASURED"
echo "ok   record-use.sh writes one quoted line per use; used.sh answers used, unused or NOT MEASURED"

# sabotage: the writer made to drop the exact column; the reader can no longer name the NEVRA
sab=$tmp/sab-record-use.sh
sed 's|printf .%s\\t%s\\t%s\\t%s\\t%s\\n. "$kind" "$when" "$who" "$exact" "$evidence"|printf "%s\\t%s\\t%s\\t%s\\n" "$kind" "$when" "$who" "$evidence"|' "$ru" > "$sab"
! cmp -s "$ru" "$sab" || fail "sabotage: the exact column was not found in record-use.sh"
t2=$tmp/sab/rpm; mkdir -p "$t2"
bash "$sab" "$t2" omx-dsp 0.35.0 install host:box1 omx-dsp-0.35.0-1.fc45.x86_64 box1 > /dev/null
"$used" "$t2" omx-dsp 0.35.0 2>&1 | grep -qF 'omx-dsp-0.35.0-1.fc45.x86_64' && fail "sabotage: with the exact column dropped the refusal still names the NEVRA"
echo "ok   sabotage: record-use.sh without the exact column leaves the refusal unable to name the NEVRA (NOT MEASURED)"

# ---- build numbers
bn=$a/publish-rpms/build-number.sh
paths='rpm/fedora/45/x86_64/foo-1.0-1.fc45.x86_64.rpm
staging/rpm/fedora/45/x86_64/foo-devel-1.0-3.fc45.x86_64.rpm
devel/rolling/rpm/fedora/45/x86_64/foo-1.0-9.git1700000000.0123abc.fc45.x86_64.rpm
rpm/fedora/45/x86_64/foo-1.0.1-7.fc45.x86_64.rpm
deb/debian/trixie/amd64/bar_2.0_amd64.deb
devel/rolling/deb/debian/trixie/amd64/bar_2.0-4_amd64.deb
deb/debian/trixie/amd64/baz_3.0_amd64.deb'
[ "$("$bn" 1.0 'foo*' <<< "$paths")" = 4 ] || fail "build-number.sh: not one more than staging's foo-devel 1.0-3 (snapshots and 1.0.1 not counted)"
[ "$("$bn" 2.0 bar <<< "$paths")" = 5 ] || fail "build-number.sh: not one more than devel's bar 2.0-4"
[ "$("$bn" 3.0 baz <<< "$paths")" = 2 ] || fail "build-number.sh: a native deb is not build 1"
[ "$("$bn" 9.9 foo <<< "$paths")" = 1 ] || fail "build-number.sh: a version nothing holds is not build 1"
echo "ok   build-number.sh: one more than any level holds, snapshots not counted, a native deb is build 1"

# ---- build records per build number
mkdir -p "$tmp/pbin"
cat > "$tmp/pbin/rpm" <<'STUB'
#!/bin/bash
# rpm -qp --nosignature --qf '%{VERSION} %{RELEASE}\n' <file>: read from <name>-<version>-<release>.<arch>.rpm
b=${*: -1}; b=${b##*/}; b=${b%.*.rpm}; r=${b##*-}; b=${b%-*}; echo "${b##*-} $r"
STUB
chmod +x "$tmp/pbin/rpm"
rb=$a/publish-rpms/record-built.sh rt=$tmp/rec/staging/rpm A=0123456789abcdef0123456789abcdef01234567 B=89abcdef0123456789abcdef0123456789abcdef
mkdir -p "$rt/built/foo"; echo "$A" > "$rt/built/foo/1.0.commit"
PATH=$tmp/pbin:$PATH "$rb" "$rt" "$B" foo x/foo-1.0-1.fc45.x86_64.rpm > "$tmp/o" 2>&1 && fail "record-built.sh let another commit be build 1 over a record from before the build numbers"
grep -qF 'build 1 of 1.0 is recorded as built by' "$tmp/o" || { cat "$tmp/o"; fail "the refusal does not say a build number is built once"; }
PATH=$tmp/pbin:$PATH "$rb" "$rt" "$B" foo x/foo-1.0-2.fc45.x86_64.rpm x/foo-devel-1.0-2.fc45.x86_64.rpm > "$tmp/o" 2>&1 || { cat "$tmp/o"; fail "record-built.sh refused build 2"; }
[ "$(cat "$rt/built/foo/1.0-2.commit")" = "$B" ] || fail "record-built.sh did not record build 2 in 1.0-2.commit"
[ "$(cat "$rt/built/foo/1.0.commit")" = "$B" ] || fail "1.0.commit is not the newest build's commit"
PATH=$tmp/pbin:$PATH "$rb" "$rt" "$A" foo x/foo-1.0-2.fc45.x86_64.rpm > "$tmp/o" 2>&1 && fail "record-built.sh let another commit be build 2"
PATH=$tmp/pbin:$PATH "$rb" "$rt" "$A" foo x/foo-1.0-1.fc45.x86_64.rpm > "$tmp/o" 2>&1 || { cat "$tmp/o"; fail "record-built.sh refused build 1's own commit"; }
[ "$(cat "$rt/built/foo/1.0.commit")" = "$B" ] || fail "recording build 1 again moved the newest pointer off build 2"
echo "ok   record-built.sh records every build number once and keeps <version>.commit at the newest"

# ---- the backfill
bf=$a/record-use/backfill-use.sh ch=$tmp/bf
mkdir -p "$ch/rpm/built/omx-lib" "$ch/deb" "$ch/staging/rpm"
printf 'omx-lib-devel\t3.13.0\tfull\tfc45/x86_64\n' > "$ch/rpm/cells.tsv"; echo "$A" > "$ch/rpm/built/omx-lib/3.13.0.commit"; echo "$A" > "$ch/rpm/built/omx-lib/3.13.0-1.commit"
RECORD_WHEN=2026-12-07T00:00Z "$bf" "$ch" production > /dev/null
"$used" "$ch/rpm" omx-lib 3.13.0 | grep -qF 'promote catch-up' || fail "backfill: production's built/ name is not used"
"$used" "$ch/rpm" omx-lib-devel 3.13.0 > /dev/null || fail "backfill: production's cells.tsv name is not used"
[ ! -e "$ch/rpm/used/omx-lib/3.13.0-1.tsv" ] || fail "backfill: a build number's record was read as a version"
s1=$(cat "$ch"/rpm/used/*/*.tsv | wc -l); RECORD_WHEN=2026-12-07T01:00Z "$bf" "$ch" production > /dev/null
[ "$(cat "$ch"/rpm/used/*/*.tsv | wc -l)" = "$s1" ] || fail "backfill run again added lines"
echo 'omx-new 2.0 rpm' | "$bf" "$ch" staging proofs/wave-x/promote-proof.txt > /dev/null
"$used" "$ch/staging/rpm" omx-new 2.0 | grep -qF 'proofs/wave-x/promote-proof.txt' || fail "backfill: staging's proven version is not used, citing its proof"
"$bf" "$ch" devel/rolling > /dev/null 2>&1 && fail "backfill wrote devel"
echo "ok   backfill-use.sh: production served = used, staging only where a proof names it, devel refused"
echo "ok   republish-records: all passed"
