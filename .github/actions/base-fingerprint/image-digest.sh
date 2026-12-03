#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# image-digest.sh <container id>: the digest of the image a job's container was created from (#404; the one-base spec,
# section 5), read from the docker daemon over the socket the runner mounts into every container job.
#
# Pre:  the docker socket (DOCKER_SOCK, default /var/run/docker.sock) is mounted and curl is installed; <container id>
#       is the job container's id or a prefix of it (job.container.id, or the container's hostname, the 12-hex id
#       docker gives a container created with no --hostname).
# Post: stdout is `sha256:<64 hex>`, the RepoDigest of the image the container runs, of the repository its config names
#       (fedora:45 -> fedora@sha256:...; a container created from <repo>@sha256:<d> answers <d>). The digest is the one
#       the pull resolved the tag to, the same the runner's "Digest:" line prints.
# Refusals (exit 1, the reason on stderr, nothing on stdout): no socket, no curl, a container or image the daemon does
#       not answer for, no RepoDigest of the config's repository (an image built locally, never pulled).
# JSON is read with grep and sed: neither python nor jq is assumed in a fedora or debian container.
set -euo pipefail
id=${1:?usage: image-digest.sh <container id>}
sock=${DOCKER_SOCK:-/var/run/docker.sock}
no() { echo "image-digest: $*" >&2; exit 1; }
[[ $id =~ ^[0-9a-f]{12,64}$ ]] || no "'$id' is not a container id"
[ -S "$sock" ] || [ -e "$sock" ] || no "no docker socket at $sock (a runner that mounts none, or a job outside a container)"
command -v curl >/dev/null || no "curl is not installed: the docker socket cannot be read"
get() { curl -fsS --max-time 20 --unix-socket "$sock" "http://d/$1" 2>/dev/null || no "the daemon has no answer for $1"; }
c=$(get "containers/$id/json")
img=$(grep -o '"Image":"sha256:[0-9a-f]\{64\}"' <<<"$c" | head -1 | sed 's/.*"\(sha256:[^"]*\)"/\1/') || true
[ -n "$img" ] || no "container $id names no image id"
cfg=$(grep -o '"Image":"[^"]*"' <<<"$c" | grep -v '"Image":"sha256:' | head -1 | sed 's/^"Image":"\(.*\)"$/\1/') || true
[ -n "$cfg" ] || no "container $id names no image in its config"
if [[ $cfg =~ @(sha256:[0-9a-f]{64})$ ]]; then echo "${BASH_REMATCH[1]}"; exit 0; fi
# the repository of <repo>[:tag]: a tag follows the last colon after the last slash (a registry port precedes a slash)
want_repo=$cfg; last=${cfg##*/}; [[ $last == *:* ]] && want_repo=${cfg%:*}
i=$(get "images/$img/json")
list=$(grep -o '"RepoDigests":\[[^]]*\]' <<<"$i" | sed 's/^"RepoDigests":\[//; s/\]$//' | tr ',' '\n' | tr -d '"') || true
d=
while read -r rd; do
  [ -n "$rd" ] || continue
  if [ -z "$want_repo" ] || [ "${rd%@*}" = "$want_repo" ] || [ "${rd%@*}" = "docker.io/library/$want_repo" ]; then d=${rd#*@}; break; fi
done <<<"$list"
[[ $d =~ ^sha256:[0-9a-f]{64}$ ]] || no "no RepoDigest of $want_repo for image $img (RepoDigests: ${list//$'\n'/ })"
echo "$d"
