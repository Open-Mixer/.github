# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
"""Which add-openmixer steps of a workflow are THE channel's and which add a second channel (build-rpm.yml, build-deb.yml).

The first channel's step carries the unit, the staging and the devel-channel inputs and is counted by the staging tests (once,
before the build). The second channel's step (FreeREAC's) is allowed only under `if: inputs.also-release-package
!= ''` and must take none of those inputs: a second channel never reads staging or a unit's pins. The tests read this file so
that the difference is written once.
"""

SECOND_IF = "inputs.also-release-package != ''"
FIRST_ONLY = ('unit', 'staging', 'staging-bootstrap', 'devel-channel', 'devel-base')


def is_add(step):
    """PRE: step is a workflow step (a dict). POST: whether it uses the add-openmixer action."""
    return "/actions/add-openmixer@" in str(step.get("uses", ""))


def is_second(step):
    """POST: whether the step is the second channel's: an add-openmixer step whose condition is exactly SECOND_IF."""
    return is_add(step) and str(step.get("if", "")).strip() == SECOND_IF


def first_channel(steps):
    """The add-openmixer steps that are the first channel's, in order (the second channel's are left out)."""
    return [s for s in steps if is_add(s) and not is_second(s)]


def second_problems(steps, where):
    """What is wrong with the second channel's steps: one that takes an input only the first channel reads, one that names the
    second channel's inputs without the exact condition, and more than one."""
    out = []
    second = [s for s in steps if is_second(s)]
    if len(second) > 1:
        out.append(f"{where}: {len(second)} second-channel steps, want at most 1")
    for s in second:
        for k in FIRST_ONLY:
            if k in (s.get("with") or {}):
                out.append(f"{where}: the second channel's step takes {k}, which only the first channel reads")
    for s in steps:
        if is_add(s) and not is_second(s) and "also-" in str((s.get("with") or {})) + str(s.get("if", "")):
            out.append(f"{where}: an add-openmixer step names the second channel's inputs without `if: {SECOND_IF}`")
    return out
