#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Lay out KXStudio's linuxsampler-plugins source package for this Debian release: packaging/linuxsampler/make-source.sh does it, for
# every KXStudio source of the LinuxSampler packages (packaging/linuxsampler/README.md).
#
#   make-source.sh <dir>
exec "$(dirname "${BASH_SOURCE[0]}")/../linuxsampler/make-source.sh" "${1:?usage: make-source.sh <dir>}" linuxsampler-plugins
