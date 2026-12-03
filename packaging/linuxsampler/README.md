<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
<!-- Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com> -->

# LinuxSampler with r3593 for Zynthian

LinuxSampler 2.1.1, as KXStudio packages it, dies while it loads an SFZ whose regions set `loccN`/`hiccN` on
more than one MIDI controller. Both `linuxsampler` 5:2.1.1-1kxstudio2 and `linuxsampler-lv2` 5:2.1.1-1kxstudio5
die with SIGSEGV in `sfz::LookupTable::LookupTable`. The lookup table reads `dims[dim]` past its end for the
controller dimensions. Zynthian's "Accurate Salamander Grand" (`AccurateSalamanderGrand-Z.sfz`) is one such
instrument: its pedal noise is gated by `locc22` and triggered by `on_locc64`.

LinuxSampler fixed this in svn r3593 (Andreas Persson, 2019-09-02), released in 2.2.0. The fix applies to 2.1.1
as is. Here it is one quilt patch, `patches/linuxsampler-sfz-lookup-multi-cc.patch`, with a DEP-3 header. We asked
KXStudio for a rebuild in [KXStudio/Repository#331](https://github.com/KXStudio/Repository/issues/331). Until
they rebuild, this build is the fix: [Open-Mixer/.github#401](https://github.com/Open-Mixer/.github/issues/401),
for [Open-Mixer/zynthian-sys#93](https://github.com/Open-Mixer/zynthian-sys/issues/93).

## What is built

The sources are KXStudio's own source packages, pinned in `.github/pins.txt` by the URL and sha256 of each `.dsc`
(the `kxstudio-*` lines). `make-source.sh` fetches every file the `.dsc` names, checks each against the `.dsc`'s
sums and unpacks it with `dpkg-source`. KXStudio's tarball, `debian/` and patches are untouched, except for
what trixie does not carry:

| Source | KXStudio version | Ours | Changed for trixie |
|---|---|---|---|
| `libgig-static` | 5:4.2.0-1kxstudio2 | +omx1, built and never published | Debian's `libsndfile1-dev` in place of KXStudio's `libsndfile-static` |
| `linuxsampler` | 5:2.1.1-1kxstudio2 | 5:2.1.1-1kxstudio2+omx1: `linuxsampler` | r3593; `trixie-patches/`; `trixie-rules.patch` |
| `linuxsampler-plugins` | 5:2.1.1-1kxstudio5 | 5:2.1.1-1kxstudio5+omx1: `linuxsampler-lv2` only | r3593; `trixie-patches/`; `trixie-rules.patch`; `debian-lv2-only.patch` |

- `trixie-rules.patch` adds two lines to `debian/rules`. `-std=gnu++14` is needed because GCC 14 builds C++17,
  which refuses the dynamic exception specifications in 2.1.1's headers. `HAVE_UNIX98=1` is needed because
  configure's UNIX98 probe calls `exit()` without `<stdlib.h>`. That is an error under GCC 14, so the probe answers
  "no" on glibc. configure's own message says to set it.
- `trixie-patches/lscp-bison-3.6.patch` is one more quilt patch, taken from LinuxSampler 2.2.0. Bison 3.6 removed
  `YYTERROR`, which `lscp.y` uses. The build regenerates the LSCP parser with trixie's Bison 3.8 (KXStudio's
  `debian/rules` runs `make -f Makefile.svn`), so without the patch it does not compile. 2.2.0's `lscp.y` defines
  `YYTERROR` as `YYSYMBOL_YYerror` when Bison does not. Nothing else in the code of `lscp.y` differs between 2.1.1
  and 2.2.0.
- `../linuxsampler-plugins/debian-lv2-only.patch` drops the DSSI and VST plugins. The VST plugin needs KXStudio's
  `vstsdk2.4`, which nobody else carries, and Zynthian loads neither form. KXStudio's `linuxsampler-dssi` and
  `linuxsampler-vst` stay as they are.
- Both LinuxSampler sources link libgig 4.2.0 statically from `libgig-static`, as KXStudio's builds do. Debian's
  libgig is 4.4.

The epoch stays KXStudio's 5. `+omx1` makes our version sort above the KXStudio build it replaces. A KXStudio
rebuild (`-1kxstudio3`) would sort above ours and replace it, which is what we want once KXStudio carries r3593.

Lintian fails on an error only. These packages install under `/opt`, as KXStudio's do, and that is KXStudio's
layout to keep: `liblinuxsampler` and its plugin directory stay where KXStudio's packages put them, so ours replace
them file for file.

A tag `linuxsampler-*` publishes `linuxsampler` and `linuxsampler-lv2` through `.github/workflows/linuxsampler-deb.yml`,
for trixie amd64 and arm64. Where it publishes follows the channel levels: into `devel/<wave>/deb`, `<wave>` being the
repository variable `OMX_DEVEL_CHANNEL` (`devel/<wave>`). A tag without one is refused before anything is built.
The coordinator promotes the same bytes from there to staging and then to the channel root. No RPM is built,
because Fedora's hosts run neither KXStudio's LinuxSampler nor Zynthian.

## Proof

`check.sh` writes a one-second tone and an SFZ shaped like the Salamander grand: one keyed region, and one region
that CC 64 triggers and CC 22 gates. It starts `jackd` on the dummy backend and starts `linuxsampler`. Over LSCP it
creates a JACK output and an SFZ channel and loads the SFZ. LOADS means the load answered OK, the channel reports
`INSTRUMENT_STATUS: 100` and the sampler is still alive. Every build cell runs it.

`tests/linuxsampler-sfz.sh` runs as root in a `debian:trixie` container:

1. KXStudio's own `linuxsampler` (the .deb at its pinned sha256) must CRASH. This is the positive control.
2. Ours, built from the pins and installed over it, must LOAD.
3. Our version must be KXStudio's plus `+omx1` and sort above it.
4. The same source built with `LINUXSAMPLER_WITHOUT_PATCH=1` must CRASH again.

On the device, Zynthian's own check plays the real piano, native and LV2, and measures it:
`tests/linuxsampler-sfz-device-check.sh` in Open-Mixer/zynthian-sys.

## When this goes away

When KXStudio rebuilds both packages with r3593, or Zynthian moves to LinuxSampler 2.2, one commit removes all of
these together:

- this directory, `../linuxsampler-plugins` and `../libgig-static`;
- the `kxstudio-*` lines of `.github/pins.txt`;
- the workflow and the two tests;
- the apt pin in zynthian-sys (`/etc/apt/preferences.d/openmixer-linuxsampler`).
