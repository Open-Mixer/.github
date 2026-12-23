<!-- SPDX-License-Identifier: GPL-3.0-or-later -->
<!-- Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com> -->

# invada-studio-plugins-lv2, trixie's own, with the libmvec link fix

On amd64, every plugin in trixie's `invada-studio-plugins-lv2` 1.2.0+repack0-10 fails to load:
`/usr/lib/lv2/invada.lv2/inv_*.so: undefined symbol: _ZGVbN2v_exp`. jalv, plugin-hostd and every other LV2 host
refuse them.

The cause is the link order. Upstream compiles with `-O3 -ffast-math`, so gcc vectorises the `exp()` calls in
`plugin/library/common.c` into glibc's libmvec SSE variant `_ZGVbN2v_exp`. That reference lives in the static
`libinv_common.a`, which `plugin/Makefile` and `plugingui/Makefile` link after `-lc -lm`. `libm.so` is a linker script,
`GROUP ( libm.so.6 AS_NEEDED ( libmvec.so.1 ) )`. ld keeps libmvec only if a reference to it is already pending when
it reads `-lm`, and at that point there is none, so libmvec is dropped. The link is `-shared`, so the later reference
is left undefined without an error. The nine plugins, `inv_compressor_gui.so` and `inv_erreverb_gui.so` then have only
`libc.so.6` and `libm.so.6` in NEEDED.

The arm64 build of the same version loads on the Raspberry Pi. It was not examined here.

## What is built

The release's own Debian packaging repository at the commit of its 1.2.0+repack0-10 upload, named by the
`invada-studio-plugins-lv2-trixie` line of `.github/pins.txt` (`packaging/backport`, owner ruling 2026-12-07). Our
one patch, `patches/1050-link-libm-after-static-libs.patch`, moves `-lc -lm` after the static libraries, so ld sees
the pending reference and libmvec.so.1 goes into NEEDED.

This is a fix to the version trixie ships, not a newer one, versioned as every Debian rebuild of ours is (owner ruling
2026-12-11): `1.2.0+repack0-10+deb13u0omx1`. That sorts above trixie's build and below Debian's first stable update
(`+deb13u1`), so a Debian stable or security update of the package still replaces ours. The shared make-source reads
the release's version from the apt index and refuses a source older than it.

## Proof

`check.sh` runs in every build cell, and checks every `inv_*.so` the package installs:
- no undefined `_ZGV*` symbol unless libmvec.so.1 is in its NEEDED;
- `dlopen` with `RTLD_NOW` succeeds.
Then every plugin of the bundle is instantiated through lilv at 48 kHz, every port is connected, and it runs 256
frames with finite output.

`tests/invada-studio-plugins-lv2-backport.sh` runs as root in a `debian:trixie` container:
1. On amd64, trixie's own package must FAIL the check on `_ZGVbN2v_exp`. This is the positive control.
2. Ours, built from the pin with the patch, must be `<trixie's version>+deb13u0omx1`, between trixie's version and
   `+deb13u1`, and must PASS the check.
3. The same source built without the patch (`INVADA_WITHOUT_PATCH=1`) must FAIL the check again on amd64. This is
   the sabotage arm.

## When this goes away

When Debian's trixie package carries the fix (a stable update), one commit removes this directory, the
`invada-studio-plugins-lv2-trixie` line of `.github/pins.txt` and `tests/invada-studio-plugins-lv2-backport.sh`.
