<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
<!-- Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com> -->

# pipewire, Debian testing's, for trixie

Since PipeWire 1.3.81, `jack_client_close` frees a client's port memory maps twice
([PipeWire #5455](https://gitlab.freedesktop.org/pipewire/pipewire/-/issues/5455)): a JACK client that closes with
linked ports, as mod-host removing a plugin does, can crash. Upstream fixed it in 3aa4cf18f, first released in 1.6.10.
Debian trixie and Raspberry Pi OS ship 1.4.2. The Zynthian PipeWire option needs the fix, and our measurements state
the PipeWire they ran on: the latest release with our patches.

## What is built

A Debian backport (`packaging/backport`, owner ruling 2026-12-07): trixie-backports carries 1.6.9, before the newest
release, so this is Debian testing's packaging repository at the commit of its 1.6.12-1 upload, named by the
`pipewire-trixie` line of `.github/pins.txt`, rebuilt for trixie as Debian builds a backport, versioned as every Debian
rebuild of ours is (owner ruling 2026-12-11), `1.6.12-1+deb13u0omx1`. It sorts above trixie's 1.4.2-1,
trixie-backports' 1.6.9-2~bpo13+1, Raspberry Pi OS's 1.4.2-1+rpt5 and the Zynthian image's 1.4.2-1+rpt5+zynthian1.

Our patches go in `patches/`, each appended to `debian/patches/series`. There are none today: the one we carried,
#5455's, is upstream from 1.6.10.

Debian's own trixie-backports build of 1.6.9 changed nothing in the packaging but the branch and the uploader. 1.6.12
Build-Depends on `libcamera-dev (>= 0.6.0)`, which trixie has at 0.5, so `backports-build-deps` takes it from
trixie-backports while it builds, as Debian's backports are built, with the `libdw-dev` and `libelf-dev` that
trixie-backports' libcamera0.7 then needs; each as `<package>/trixie-backports`, so everything else stays trixie's. Only
`libspa-0.2-libcamera` (and `pipewire-libcamera`) link libcamera, and only they need trixie-backports to install. wireplumber is not rebuilt: 1.6.12 asks for `wireplumber (>= 0.5.0)` and
trixie has 0.5.8.

The deb-deps action builds every binary package of the source with Debian's own `debian/`. Lintian fails on an error
only. A tag `pipewire-*` publishes them through `.github/workflows/debian-backport-deb.yml`.

## Proof

`check.sh` runs in every build cell: the daemon starts on its own config, `pw-jack` makes `jack_lsp` load
pipewire-jack's libjack, the server reports the installed version, and a JACK client's port is listed while it runs
and gone after it closes. `tests/pipewire-backport.sh` runs as root in a `debian:trixie` container:

1. trixie's pipewire-jack must be older than 1.6.10. This is the positive control.
2. Ours, built from the pin and installed over it, must be 1.6.10 or newer and sort above trixie's and the Zynthian
   image's 1.4.2.
3. `check.sh` must PASS on ours.
4. `check.sh` asked for trixie's version must FAIL: the check can fail.

## When this goes away

When trixie-backports carries 1.6.10 or newer and none of our patches is left, one commit removes this directory, the
`pipewire-trixie` line of `.github/pins.txt` and `tests/pipewire-backport.sh`, and the channel takes the backports
binary as it is.
