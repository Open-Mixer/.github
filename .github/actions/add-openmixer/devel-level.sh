#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Which devel channel does this run read? Writes channel=<devel/...> or channel= (none) to $GITHUB_OUTPUT.
#
#   WAVE RELEASE_PACKAGE DEVEL_PR PUSH_DEVEL GITHUB_OUTPUT  devel-level.sh
#
# Pre:  WAVE is the caller's devel-channel input (empty, <name> or devel/<name>); DEVEL_PR is devel-pr.sh's answer;
#       PUSH_DEVEL is 'true' on a push to devel.
# Post: a caller naming a channel keeps it (devel/<name>); otherwise a run of the OpenMixer channel that is a pull
#       request into devel (or a dispatch of its head) or a push to devel reads the ONE rolling devel channel
#       (`channel-level.sh devel`, owner ruling 2026-12-07: one devel channel, no per-wave channel, no variable); every
#       other run reads none. Nothing else is written.
set -euo pipefail
: "${GITHUB_OUTPUT:?devel-level.sh writes its answer to GITHUB_OUTPUT}"
here=$(dirname "$(readlink -f "$0")")
if [ -n "${WAVE:-}" ]; then
    ch=devel/${WAVE#devel/}
elif [ "${RELEASE_PACKAGE:-}" = openmixer-release ] && { [ "${DEVEL_PR:-}" = true ] || [ "${PUSH_DEVEL:-}" = true ]; }; then
    ch=$("$here/../publish-rpms/channel-level.sh" devel)
    echo "add-openmixer: no devel-channel named, a run into devel: the one devel channel $ch is read"
else
    ch=
fi
echo "channel=$ch" >> "$GITHUB_OUTPUT"
