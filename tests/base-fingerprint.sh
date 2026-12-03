#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# actions/base-fingerprint/fingerprint.sh over a stub rpm and dpkg: the fingerprint is the canonical JSON the reader
# (the merge door's reader) takes its sha256 over, byte for byte (python's json.dumps with sort_keys
# and no spaces); only our packages are in it; a job with no digest is image none; an unsafe name is refused; the sha
# moves when one EVR moves and not when an unrelated package does. Sabotage: a copy that does not sort the packages
# must fail the canon arm.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
fp=$here/.github/actions/base-fingerprint/fingerprint.sh
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0; ok() { echo "ok   $1"; }; no() { echo "FAIL $1"; fail=1; }
mkdir -p "$t/bin"
cat > "$t/bin/rpm" <<'Y'
#!/bin/bash
[ "$1" = -q ] && exit 0
printf '%s\n' "${RPMS:-plugin-qualify (none):0.23.6-1.fc45
omx-dsp (none):0.34.12-1.fc45
glibc (none):2.42-1.fc45
libomxdsp1 1:0.34.12-1.fc45}"
Y
printf '#!/bin/bash\necho 15.1.1\n' > "$t/bin/gcc"; chmod +x "$t/bin/rpm" "$t/bin/gcc"
printf 'ID=fedora\nVERSION_ID=45\n' > "$t/os"
canon() { python3 -I -c 'import json,sys,hashlib; d=json.load(open(sys.argv[1])); c=json.dumps(d["fingerprint"],sort_keys=True,separators=(",",":")).encode(); print("same" if hashlib.sha256(c).hexdigest()==d["sha256"] else "differs")' "$1"; }
run() { PATH=$t/bin:/usr/bin:/bin FP_OS_RELEASE=$t/os bash "${FPX:-$fp}" "$1"; }
FP_CHANNEL=devel/w1 FP_BASES="devel/w0" FP_IMAGE=sha256:$(printf 'a%.0s' $(seq 64)) run "$t/a.json" > "$t/a.out"
[ "$(canon "$t/a.json")" = same ] && ok "the sha256 is python's canonical json's" || no "canon differs: $(cat "$t/a.json")"
python3 -I -c 'import json,sys; f=json.load(open(sys.argv[1]))["fingerprint"]; assert list(f["packages"])==["libomxdsp1","omx-dsp","plugin-qualify"], f; assert f["cell"]=="fc45/'"$(uname -m)"'"; assert f["channel"]=="devel/w1" and f["bases"]==["devel/w0"]; assert f["toolchain"]["gcc"]=="15.1.1"; assert f["packages"]["libomxdsp1"]=="1:0.34.12-1.fc45"' "$t/a.json" \
  && ok "our packages only, sorted, epoch kept, cell, channel, bases, toolchain" || no "content: $(cat "$t/a.json")"
FP_CHANNEL=devel/w1 run "$t/b.json" 2> "$t/b.err" >/dev/null
grep -q '"image":"none"' "$t/b.json" && grep -q 'never equal' "$t/b.err" && ok "no digest is image none, said" || no "image none: $(cat "$t/b.json" "$t/b.err")"
FP_CHANNEL=devel/w1 RPMS=$'plugin-qualify (none):0.23.6-1.fc45\nomx-dsp (none):0.34.12-1.fc45\nglibc (none):2.43-1.fc45\nlibomxdsp1 1:0.34.12-1.fc45' run "$t/c.json" >/dev/null 2>&1
FP_CHANNEL=devel/w1 RPMS=$'plugin-qualify (none):0.23.6-1.fc45\nomx-dsp (none):0.34.13-1.fc45\nlibomxdsp1 1:0.34.12-1.fc45' run "$t/d.json" >/dev/null 2>&1
sb=$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["sha256"])' "$t/b.json")
sc=$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["sha256"])' "$t/c.json")
sd=$(python3 -I -c 'import json,sys;print(json.load(open(sys.argv[1]))["sha256"])' "$t/d.json")
[ "$sb" = "$sc" ] && ok "an unrelated package (glibc) moving leaves the sha" || no "glibc moved the sha"
[ "$sb" != "$sd" ] && ok "omx-dsp moving moves the sha" || no "omx-dsp did not move the sha"
if RPMS='plugin-x (none):1.0"bad' run "$t/e.json" >/dev/null 2>&1; then no "an unsafe version was written"; else ok "an unsafe version is refused"; fi
# SABOTAGE: the packages left unsorted must fail the canon arm
sed 's/| LC_ALL=C sort -u -k1,1 //' "$fp" > "$t/unsorted.sh"
FPX=$t/unsorted.sh FP_CHANNEL=devel/w1 run "$t/s.json" >/dev/null 2>&1
[ "$(canon "$t/s.json")" = differs ] && ok "SABOTAGE: unsorted packages break the canon (the first arm catches it)" || no "sabotage did not land"
exit $fail
