#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Prove the installed invada-studio-plugins-lv2 loads in an LV2 host.
#
#   check.sh
#
# Runs in a Debian container with the package under test installed, plus check-deps. For every inv_*.so the package
# installs:
#   - an undefined libmvec symbol (_ZGV*) is only allowed when libmvec.so.1 is in its NEEDED (readelf -d);
#   - dlopen with RTLD_NOW succeeds, so every symbol resolves at load, as an LV2 host loads it.
# Then every LV2 plugin of the package's bundle is instantiated through lilv at 48 kHz, every port connected, activated,
# and run for 256 frames, and its audio outputs must be finite.
# Exit 0 PASS, 1 FAIL naming each plugin or library that failed, 2 the check could not run.
set -uo pipefail

pkg=invada-studio-plugins-lv2
dpkg-query -W -f='check: ${Package} ${Version}\n' "$pkg" 2>/dev/null || { echo "check: $pkg is not installed" >&2; exit 2; }
for c in readelf nm python3; do command -v "$c" >/dev/null || { echo "check: no $c installed" >&2; exit 2; }; done
mapfile -t libs < <(dpkg -L "$pkg" | grep -E '/inv_[^/]*\.so$' | sort)
[ "${#libs[@]}" -gt 0 ] || { echo "check: $pkg installs no inv_*.so" >&2; exit 2; }
bundle=$(dirname "${libs[0]}")
failures=0

for so in "${libs[@]}"; do
    vec=$(nm -D --undefined-only "$so" | awk '$2 ~ /^_ZGV/ {print $2}' | tr '\n' ' ')
    if [ -n "$vec" ] && ! readelf -d "$so" | grep -q 'NEEDED.*\[libmvec\.so\.1\]'; then
        echo "check: FAIL, $(basename "$so") needs ${vec% } but libmvec.so.1 is not in its NEEDED"
        failures=$((failures + 1))
    fi
done

python3 -I - "$bundle" "${libs[@]}" <<'PY' || failures=$((failures + 1))
import ctypes, os, sys
import lilv, numpy

bundle, libs = sys.argv[1], sys.argv[2:]
bad = 0
for so in libs:
    try:
        ctypes.CDLL(so, mode=os.RTLD_NOW | os.RTLD_LOCAL)
    except OSError as e:
        print("check: FAIL, dlopen %s: %s" % (os.path.basename(so), e))
        bad += 1
print("check: %d of %d libraries dlopen with RTLD_NOW" % (len(libs) - bad, len(libs)))

world = lilv.World()
world.load_bundle(world.new_file_uri(None, bundle + "/"))
audio, control = world.new_uri(lilv.LILV_URI_AUDIO_PORT), world.new_uri(lilv.LILV_URI_CONTROL_PORT)
out_uri = world.new_uri(lilv.LILV_URI_OUTPUT_PORT)
plugins = list(world.get_all_plugins())
ran = 0
def run_one(p):
    """Instantiate p at 48 kHz, connect every port, run 256 frames; None when its outputs are finite, else why not."""
    inst = lilv.Instance(p, 48000.0)
    if inst is None or not inst.instance or not inst.instance[0]:
        return "it does not instantiate"
    bufs, outs = [], []
    for i in range(p.get_num_ports()):
        port = p.get_port_by_index(i)
        if port.is_a(audio):
            b = numpy.zeros(256, numpy.float32)
            if port.is_a(out_uri):
                outs.append(b)
        else:
            b = numpy.zeros(1, numpy.float32)
            if port.is_a(control) and not port.is_a(out_uri):
                d, _, _ = port.get_range()
                b[0] = float(str(d)) if d is not None else 0.0
        bufs.append(b)
        inst.connect_port(i, b)
    inst.activate()
    inst.run(256)
    inst.deactivate()
    return None if all(numpy.isfinite(o).all() for o in outs) else "it puts out a non-finite sample"

for p in plugins:
    uri = str(p.get_uri())
    try:
        why = run_one(p)
    except Exception as e:
        why = "%s: %s" % (type(e).__name__, e)
    if why:
        print("check: FAIL, %s: %s" % (uri, why))
        bad += 1
    else:
        ran += 1
print("check: %d of %d plugins instantiate and run 256 frames" % (ran, len(plugins)))
if not plugins:
    print("check: FAIL, lilv finds no plugin in %s" % bundle)
    bad += 1
sys.exit(1 if bad else 0)
PY
[ "$failures" = 0 ] && { echo "check: PASS, every inv_*.so loads and every plugin runs"; exit 0; }
echo "check: FAIL"
exit 1
