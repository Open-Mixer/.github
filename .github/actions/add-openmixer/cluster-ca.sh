#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Make a job container trust the cluster CA before anything points at the cluster's package repository.
#
#   BASE_URL=<channel base> [OMX_CLUSTER_CA_PEM=<pem>] cluster-ca.sh
#
# The devel channel is served by pkg.0cs.lan, whose certificate the cluster CA signed, and a job container does not
# trust that CA. The runner delivers the CA in the environment as OMX_CLUSTER_CA_PEM (the cluster runners' manifests,
# the host runners' play: owner 2026-12-09); this installs it into the container's own trust store, fedora
# (/etc/pki/ca-trust/source/anchors + update-ca-trust) or debian (/usr/local/share/ca-certificates +
# update-ca-certificates). TLS and the gpg checks stay ON: never sslverify=0, never gpgcheck=0, never [trusted=yes].
# A BASE_URL on the cluster (*.0cs.lan) with no OMX_CLUSTER_CA_PEM is refused by name, not left to a TLS error three
# steps later. A BASE_URL elsewhere (www.openmixer.org) needs no CA and the variable is left alone.
# CA_ROOT prefixes the trust directories (the self-test's scratch root); it is empty in a job.
set -euo pipefail
base=${BASE_URL:-https://www.openmixer.org}
pem=${OMX_CLUSTER_CA_PEM:-}
host=${base#*://}; host=${host%%/*}; host=${host%%:*}
if [ -z "$pem" ]; then
    case $host in
        *.0cs.lan) echo "cluster-ca: no cluster CA: this runner can't read the devel channel ($base): OMX_CLUSTER_CA_PEM is not set" >&2; exit 1 ;;
        *) exit 0 ;;
    esac
fi
grep -q -- '-----BEGIN CERTIFICATE-----' <<<"$pem" || { echo "cluster-ca: OMX_CLUSTER_CA_PEM holds no PEM certificate" >&2; exit 1; }
root=${CA_ROOT:-}
if command -v update-ca-trust >/dev/null; then
    dest=$root/etc/pki/ca-trust/source/anchors/0cs-lan-ca.crt
    mkdir -p "$(dirname "$dest")"; printf '%s\n' "$pem" > "$dest"; chmod 644 "$dest"
    update-ca-trust
else
    if ! command -v update-ca-certificates >/dev/null; then
        apt-get update -qq && apt-get install -y --no-install-recommends ca-certificates
    fi
    dest=$root/usr/local/share/ca-certificates/0cs-lan-ca.crt
    mkdir -p "$(dirname "$dest")"; printf '%s\n' "$pem" > "$dest"; chmod 644 "$dest"
    update-ca-certificates
fi
echo "cluster-ca: the cluster CA trusted ($dest)"
