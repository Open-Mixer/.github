#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# actions/base-fingerprint/image-digest.sh over a stub curl standing for the docker socket (#404): the digest recorded is
# the RepoDigest of the image the job's container was created from, matched to the repository its config names
# (fedora:45 -> fedora@sha256:...), never another repository's; a container pinned by digest answers that digest; no
# socket, no curl, a container id the daemon does not know or no matching RepoDigest is exit 1 with the reason and no
# digest. Found 2026-12-03: every fingerprint of n28 carried image none. Sabotage: a copy that takes the first
# RepoDigest whatever its repository must fail the "matched" arm.
set -euo pipefail
here=$(cd "$(dirname "$0")/.." && pwd)
dg=$here/.github/actions/base-fingerprint/image-digest.sh
t=$(mktemp -d); trap 'rm -rf "$t"' EXIT
fail=0; ok() { echo "ok   $1"; }; no() { echo "FAIL $1"; fail=1; }
A=$(printf 'a%.0s' $(seq 64)); B=$(printf 'b%.0s' $(seq 64)); I=$(printf 'c%.0s' $(seq 64))
mkdir -p "$t/bin"; : > "$t/sock"
cat > "$t/bin/curl" <<'Y'
#!/bin/bash
url=${*: -1}
case $url in
  http://d/containers/47a4c7fe0be9/json) printf '{"Id":"47a4c7fe0be9%s","Image":"sha256:%s","Config":{"Hostname":"47a4c7fe0be9","Image":"%s"}}' "$(printf '0%.0s' $(seq 52))" "$IMGID" "${CFG:-fedora:45}" ;;
  http://d/images/sha256:*/json) printf '{"Id":"sha256:%s","RepoTags":["fedora:45"],"RepoDigests":[%s]}' "$IMGID" "$REPODIGESTS" ;;
  *) printf '{"message":"No such container"}'; exit 22 ;;
esac
Y
chmod +x "$t/bin/curl"
run() { PATH=$t/bin:/usr/bin:/bin IMGID=$I DOCKER_SOCK=$t/sock bash "${DGX:-$dg}" "$@"; }
out=$(REPODIGESTS="\"quay.io/other/fedora@sha256:$B\",\"fedora@sha256:$A\"" run 47a4c7fe0be9 2>&1) || true
[ "$out" = "sha256:$A" ] && ok "the RepoDigest of the repository the container's config names (fedora:45 -> fedora@)" || no "matched: $out"
out=$(CFG="fedora@sha256:$A" REPODIGESTS="\"fedora@sha256:$A\"" run 47a4c7fe0be9 2>&1) || true
[ "$out" = "sha256:$A" ] && ok "a container pinned by digest answers that digest" || no "pinned: $out"
if out=$(REPODIGESTS="\"quay.io/other/fedora@sha256:$B\"" run 47a4c7fe0be9 2>&1); then no "no matching RepoDigest gave a digest: $out"
else grep -q 'no RepoDigest of fedora' <<<"$out" && ok "no RepoDigest of the config's repository: refused, said" || no "unmatched reason: $out"; fi
if out=$(REPODIGESTS="\"fedora@sha256:$A\"" run 999999999999 2>&1); then no "an unknown container gave a digest"
else grep -q '999999999999' <<<"$out" && ok "a container the daemon does not know: refused by its id" || no "unknown reason: $out"; fi
if out=$(PATH=$t/bin:/usr/bin:/bin DOCKER_SOCK=$t/none bash "$dg" 47a4c7fe0be9 2>&1); then no "no socket gave a digest"
else grep -q 'no docker socket' <<<"$out" && ok "no docker socket (a runner that mounts none): refused, said" || no "socket reason: $out"; fi
# SABOTAGE: the first RepoDigest, whatever its repository
sed 's/^want_repo=.*/want_repo=/' "$dg" > "$t/sab.sh"
out=$(DGX=$t/sab.sh REPODIGESTS="\"quay.io/other/fedora@sha256:$B\",\"fedora@sha256:$A\"" run 47a4c7fe0be9 2>&1) || true
[ "$out" != "sha256:$A" ] && ok "SABOTAGE: taking the first RepoDigest is caught by the matched arm" || no "sabotage did not land: $out"
# the action wires it: the container input, else the job container's hostname, is read when no image is given
grep -q 'image-digest.sh' "$here/.github/actions/base-fingerprint/action.yml" && ok "action.yml reads the digest through image-digest.sh" || no "action.yml does not call image-digest.sh"
exit $fail
