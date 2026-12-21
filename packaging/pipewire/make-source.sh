#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Lay out Debian testing's pipewire, rebuilt for this Debian release as a backport, with our patches
# (packaging/backport/make-source.sh; README.md says which there are).
#
#   make-source.sh <dir>
set -euo pipefail
here=$(cd "$(dirname "${BASH_SOURCE[0]}")" && pwd)
exec "$here/../backport/make-source.sh" pipewire "${1:?usage: make-source.sh <dir>}"
