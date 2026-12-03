#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# fingerprint.sh <out file>: the BASE a job ran on, written once, canonical (a devel wave
# developed on ONE base, its section 5; Open-Mixer/.github#395).
#
# Pre:  the job installed its packages (the rpm or the dpkg database is readable); the environment names
#       FP_CHANNEL (devel/<wave>, staging or empty), FP_BASES (space separated devel/<wave>), FP_IMAGE (the image digest
#       the job ran in, sha256:<64 hex>, or empty: a job with no digest).
# Post: <out file> holds one JSON object {"fingerprint": F, "sha256": S}, where F is the canonical JSON (sorted keys, no
#       spaces, no timestamp, no run id) of
#         {bases: [..], cell: "fc45/x86_64" | "trixie/arm64", channel, image: "sha256:..." | "none",
#          packages: {name: EVR of every omx-*, plugin-*, libomx*, libplugin* package installed}, schema: 1,
#          toolchain: {gcc, node, python3, rustc: the versions present}}
#       and S its sha256; stdout carries `fingerprint <cell> <S>` for the job summary. The packages and the image are
#       compared by the merge door's reader; the toolchain is recorded for the reader of a red and
#       compared through the image digest alone (ruled, owner 2026-12-03).
# Refusals: an image that is no digest is written `none` (never equal to any expected base, said on stderr); a package
#       name or version outside [A-Za-z0-9./+~:_-] is exit 1 (the canon carries no escaping); no package database exit 2.
# Python is not assumed (a fedora or debian container has none): bash, sort and sha256sum only.
set -euo pipefail
out=${1:?usage: fingerprint.sh <out file>}
SAFE='^[A-Za-z0-9./+~:_-]+$'
OURS='^(omx-|plugin-|libomx|libplugin|python3-omx|python3-plugin)'
# shellcheck source=/dev/null
. "${FP_OS_RELEASE:-/etc/os-release}"
if command -v rpm >/dev/null && rpm -q rpm >/dev/null 2>&1; then
  cell="fc${VERSION_ID%%.*}/$(uname -m)"
  pk=$(rpm -qa --qf '%{NAME} %{EPOCH}:%{VERSION}-%{RELEASE}\n' | sed 's/ (none):/ /')
elif command -v dpkg-query >/dev/null; then
  cell="${VERSION_CODENAME:?no VERSION_CODENAME in /etc/os-release}/$(dpkg --print-architecture)"
  pk=$(dpkg-query -W -f '${db:Status-Abbrev} ${Package} ${Version}\n' | awk '$1 == "ii" { print $2, $3 }')
else
  echo "fingerprint: neither rpm nor dpkg can be read: no base to record" >&2; exit 2
fi
image=${FP_IMAGE:-}
if ! [[ $image =~ ^sha256:[0-9a-f]{64}$ ]]; then
  echo "fingerprint: no image digest (${image:-empty}): written as none, never equal to an expected base" >&2
  image=none
fi
q() { [[ $1 =~ $SAFE ]] || { echo "fingerprint: '$1' is outside $SAFE" >&2; exit 1; }; printf '"%s"' "$1"; }
# packages, sorted by name in the C locale (python's sort_keys order for ASCII)
pkgs=$(grep -E "$OURS" <<<"$pk" | LC_ALL=C sort -u -k1,1 || true)
pj=; while read -r n v; do [ -n "$n" ] || continue; pj+="${pj:+,}$(q "$n"):$(q "$v")"; done <<<"$pkgs"
tj=
for t in gcc node python3 rustc; do
  command -v "$t" >/dev/null || continue
  case $t in
    gcc) v=$(gcc -dumpfullversion 2>/dev/null || gcc -dumpversion) ;;
    node) v=$(node --version); v=${v#v} ;;
    python3) v=$(python3 --version 2>&1 | awk '{print $2}') ;;
    rustc) v=$(rustc --version | awk '{print $2}') ;;
  esac
  [ -n "$v" ] && tj+="${tj:+,}\"$t\":$(q "$v")"
done
bj=; for b in ${FP_BASES:-}; do [[ $b =~ ^devel/[a-z0-9-]+$ ]] || { echo "fingerprint: base '$b' is not devel/<wave>" >&2; exit 1; }; bj+="${bj:+,}\"$b\""; done
ch=${FP_CHANNEL:-}
[ -z "$ch" ] || [ "$ch" = staging ] || [[ $ch =~ ^devel/[a-z0-9-]+$ ]] || { echo "fingerprint: channel '$ch' is not devel/<wave>, staging or empty" >&2; exit 1; }
F="{\"bases\":[$bj],\"cell\":$(q "$cell"),\"channel\":\"$ch\",\"image\":\"$image\",\"packages\":{$pj},\"schema\":1,\"toolchain\":{$tj}}"
S=$(printf '%s' "$F" | sha256sum | awk '{print $1}')
printf '{"fingerprint":%s,"sha256":"%s"}\n' "$F" "$S" > "$out"
echo "fingerprint $cell $S"
