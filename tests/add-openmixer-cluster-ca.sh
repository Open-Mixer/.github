#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# add-openmixer on a channel served by the cluster (pkg.0cs.lan, owner 2026-12-09): the cluster CA the runner delivers as
# OMX_CLUSTER_CA_PEM is trusted by the job container before anything fetches, and a runner without it fails by name.
# Proven against a REAL TLS server signed by a throwaway CA: the fetch fails with a TLS error with no CA step (red), and
# succeeds with the anchor cluster-ca.sh wrote (green). Three sabotages: no step, no variable, a variable that is no PEM.
set -euo pipefail
here=$(dirname "$(readlink -f "$0")")
act=$here/../.github/actions/add-openmixer
w=$(mktemp -d); trap 'kill ${srv:-0} 2>/dev/null || true; rm -rf "$w"' EXIT
fail() { echo "FAIL: $*" >&2; exit 1; }
command -v openssl >/dev/null && command -v curl >/dev/null || { echo "skipping: openssl and curl needed" >&2; exit 0; }
cd "$w"
openssl req -x509 -newkey rsa:2048 -nodes -keyout ca.key -out ca.crt -subj /CN=throwaway-ca -days 2 2>/dev/null
openssl req -newkey rsa:2048 -nodes -keyout s.key -out s.csr -subj /CN=localhost 2>/dev/null
printf 'subjectAltName=DNS:localhost,IP:127.0.0.1\n' > ext
openssl x509 -req -in s.csr -CA ca.crt -CAkey ca.key -CAcreateserial -out s.crt -days 2 -extfile ext 2>/dev/null
mkdir srv; echo ok > srv/index
port=$((20000 + RANDOM % 20000))
python3 -I - "$port" "$w" 2>/dev/null <<'PY' &
import http.server, ssl, sys, os
os.chdir(sys.argv[2] + "/srv")
h = http.server.HTTPServer(("127.0.0.1", int(sys.argv[1])), http.server.SimpleHTTPRequestHandler)
c = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER); c.load_cert_chain(sys.argv[2] + "/s.crt", sys.argv[2] + "/s.key")
h.socket = c.wrap_socket(h.socket, server_side=True); h.serve_forever()
PY
srv=$!
for _ in $(seq 50); do curl -s -o /dev/null --cacert ca.crt "https://localhost:$port/index" && break; sleep 0.1; done
url=https://localhost:$port/index
# a stub update-ca-trust: the anchor is all the self-test can look at without root
mkdir bin; printf '#!/bin/sh\necho update-ca-trust >> "%s/calls"\n' "$w" > bin/update-ca-trust; chmod +x bin/update-ca-trust

# red first: no CA step, the fetch fails with a TLS verify error (curl 60), never a bare success
rc=0; curl -s -o /dev/null "$url" || rc=$?
[ "$rc" = 60 ] || fail "the fetch with no CA step must fail with a TLS error (curl 60), got $rc"

# green: the PEM through the environment (newlines intact) is written to the fedora anchor dir and update-ca-trust runs
CA_ROOT=$w/root BASE_URL=https://pkg.0cs.lan OMX_CLUSTER_CA_PEM=$(cat ca.crt) PATH=$w/bin:$PATH "$act/cluster-ca.sh" >/dev/null
anchor=$w/root/etc/pki/ca-trust/source/anchors/0cs-lan-ca.crt
[ -f "$anchor" ] || fail "no anchor written"; grep -q update-ca-trust calls || fail "update-ca-trust did not run"
curl -sf "$url" --cacert "$anchor" | grep -qx ok || fail "the fetch with the anchor the step wrote did not succeed"
cmp -s "$anchor" ca.crt || fail "the anchor is not the CA delivered"

# sabotage 1: the variable unset on a cluster base is refused by name
out=$(BASE_URL=https://pkg.0cs.lan PATH=$w/bin:$PATH "$act/cluster-ca.sh" 2>&1) && fail "an unset OMX_CLUSTER_CA_PEM on pkg.0cs.lan must be refused"
grep -q "no cluster CA: this runner can't read the devel channel" <<<"$out" || fail "the refusal does not say it by name: $out"
# sabotage 2: a value that is no PEM
BASE_URL=https://pkg.0cs.lan OMX_CLUSTER_CA_PEM=junk PATH=$w/bin:$PATH "$act/cluster-ca.sh" 2>/dev/null && fail "junk accepted as a CA"
# a channel elsewhere needs no CA and touches nothing
BASE_URL=https://www.openmixer.org CA_ROOT=$w/none "$act/cluster-ca.sh"; [ ! -e "$w/none" ] || fail "wrote a CA for a channel that needs none"
# the action calls it before the first fetch, only for a cluster base, and holds no TLS or gpg switch off
python3 -I - "$act/action.yml" <<'PY'
import sys, yaml
d = yaml.safe_load(open(sys.argv[1])); run = d["runs"]["steps"][0]["run"]
assert "$GITHUB_ACTION_PATH/cluster-ca.sh" in run and run.index("$GITHUB_ACTION_PATH/cluster-ca.sh") < run.index("dnf install"), "cluster-ca.sh must run before the first dnf/curl fetch"
assert run.index("$GITHUB_ACTION_PATH/cluster-ca.sh") < run.index("curl -fsSL"), "before the deb fetch too"
# the staging and devel levels of the OpenMixer channel are read from level-url, the cluster's repository by default
# (owner 2026-12-09: development reads the internal packages), each step trusting the cluster CA before add-staging.sh
assert d["inputs"]["level-url"]["default"] == "https://pkg.0cs.lan", "the levels default to the cluster's package repository"
lv = [s for s in d["runs"]["steps"] if "add-staging.sh" in s.get("run", "")]
assert len(lv) == 2, "two level steps (staging, devel), found %d" % len(lv)
for s in lv:
    assert s["env"]["BASE_URL"] == "${{ inputs.release-package == 'openmixer-release' && inputs.level-url || inputs.base-url }}", "a level step reads level-url: %s" % s["env"]["BASE_URL"]
    r = s["run"]
    assert "$GITHUB_ACTION_PATH/cluster-ca.sh" in r and r.index("$GITHUB_ACTION_PATH/cluster-ca.sh") < r.index("add-staging.sh"), "a level step trusts the CA first"
PY
# sabotage: the staging step back on base-url reads the public mirror, and the check goes red
sab=$w/sab-action.yml
python3 -I - "$act/action.yml" "$sab" <<'PY'
import sys
s = open(sys.argv[1]).read()
i = s.index("inputs.level-url || inputs.base-url")
s = s[:i] + "inputs.base-url || inputs.base-url" + s[i + len("inputs.level-url || inputs.base-url"):]
open(sys.argv[2], "w").write(s)
PY
python3 -I - "$sab" 2>/dev/null <<'PY' && fail "a level step on the public mirror passed"
import sys, yaml
d = yaml.safe_load(open(sys.argv[1]))
for s in d["runs"]["steps"]:
    if "add-staging.sh" in s.get("run", ""):
        assert "inputs.level-url" in s["env"]["BASE_URL"]
PY
! grep -rhvE '^\s*#' "$act" | grep -E 'sslverify=0|gpgcheck=0|trusted=yes|curl -[a-zA-Z]*k' || fail "a TLS or gpg switch is off in the action"
echo "ok: add-openmixer-cluster-ca"
