#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# The Node LTS freshness check (tools/node-lts-freshness.sh, run weekly by node-lts-freshness.yml): openmixer-node holds
# the official Node binary, so a Node security release is a release of ours. Offline, over a fixture of nodejs.org's
# index.json and a fixture of openmixer's packaging/node/SHA256SUMS:
#   A. the packaged version is the newest of its LTS line -> "fresh", exit 0;
#   B. a newer release of the SAME major -> "stale <packaged> <newest>", exit 1;
#   C. a newer release of ANOTHER major (a new LTS line, or Current) never makes the pin stale;
#   D. a release of the same major that is not LTS in the index (lts false) is ignored;
#   E. no linux-x64 pin in the sums file -> exit 2 (the measurement could not be taken, never a pass);
#   F. the workflow is scheduled, dispatchable, and calls the script;
#   G. sabotage: a copy of the script that always answers fresh must fail B.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
tool=${NODE_FRESHNESS_TOOL:-$here/tools/node-lts-freshness.sh}
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0
no() { echo "FAIL $*"; fail=1; }
sums() { printf '# fixture\n%064d  node-v%s-linux-x64.tar.xz\n%064d  node-v%s-linux-arm64.tar.xz\n' 0 "$1" 0 "$1" > "$t/SHA256SUMS"; }
cat > "$t/index.json" <<'J'
[{"version":"v27.1.0","lts":false},{"version":"v26.14.0","lts":"Krypton"},{"version":"v26.13.2","lts":"Krypton"},
 {"version":"v26.15.0","lts":false},{"version":"v26.13.1","lts":"Krypton"},{"version":"v24.9.0","lts":"Iron"}]
J
run() { bash "$1" "$t/SHA256SUMS" "$t/index.json" 2>&1 || true; }
code() { bash "$1" "$t/SHA256SUMS" "$t/index.json" >/dev/null 2>&1 && echo 0 || echo $?; }
sums 26.14.0
[ "$(run "$tool")" = "fresh 26.14.0" ] && [ "$(code "$tool")" = 0 ] || no "A: newest is fresh"
sums 26.13.1
[ "$(run "$tool")" = "stale 26.13.1 26.14.0" ] && [ "$(code "$tool")" = 1 ] || no "B: same-major newer is stale"
sums 24.9.0
[ "$(run "$tool")" = "fresh 24.9.0" ] || no "C: another major's release is not our staleness"
sums 26.13.1; sed -i 's/"v26.14.0","lts":"Krypton"/"v26.14.0","lts":false/' "$t/index.json"
[ "$(run "$tool")" = "stale 26.13.1 26.13.2" ] || no "D: a non-LTS entry is ignored"
printf '# nothing pinned\n' > "$t/SHA256SUMS"
[ "$(code "$tool")" = 2 ] || no "E: no pin is exit 2"
wf=$here/.github/workflows/node-lts-freshness.yml
python3 - "$wf" <<'PY' || no "F: workflow shape"
import sys, yaml
d = yaml.safe_load(open(sys.argv[1])); on = d.get(True) or d.get("on")
assert "schedule" in on and "workflow_dispatch" in on
assert "tools/node-lts-freshness.sh" in open(sys.argv[1]).read()
PY
printf '#!/bin/bash\necho "fresh $(grep -oE "node-v[0-9.]+" "$1" | head -1 | cut -c7-)"\n' > "$t/blind.sh"
sums 26.13.1; cat > "$t/index.json" <<'J'
[{"version":"v26.14.0","lts":"Krypton"}]
J
[ "$(run "$t/blind.sh")" != "stale 26.13.1 26.14.0" ] && [ "$(run "$tool")" = "stale 26.13.1 26.14.0" ] || no "G: sabotage not told apart"
[ "$fail" = 0 ] && echo "node-lts-freshness: ok"
exit "$fail"
