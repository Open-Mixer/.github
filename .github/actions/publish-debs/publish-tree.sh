#!/bin/bash
# SPDX-License-Identifier: GPL-3.0-or-later
# Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com>
# Add DEBs to an apt tree of flat repositories laid out as <tree>/debian/<suite>/<arch>/, regenerate the
# index of every suite and sign it.
#
#   publish-tree.sh <tree> <deb dir> [<gpg key id>]     no key id: an unsigned tree, for inspection only
#
# <deb dir> holds <suite>/<package>.deb, the suite being the Debian release the package was built on. A
# package the tree already holds under the same file name is kept whatever the new build's bytes: a
# published version is immutable and a rebuild that wants in is the next build number, its revision (../publish-rpms/build-number.sh). The tree is shared with
# other projects, so nothing already in it is ever removed. REQUIRES names packages that must be in the tree
# for every suite and architecture this run places a package into, so a package is never published without
# a dependency of it that no repository serves.
#
# Release.gpg and InRelease carry ONE signature, the signing key's.
#
# THE SIGNED INDEX VOUCHES ONLY FOR WHAT IS ALREADY VOUCHED FOR. A .deb carries no signature of its own: the
# signed Release covers every package through Packages. The tree is pulled from the channel, and anyone who
# can write to the channel can leave a .deb there, so before any index is regenerated every package this run
# did not place must be listed, with the same SHA256, in its suite's previous Packages, whose InRelease
# verifies against the keys the channel serves or this run signs with. Anything else makes the run refuse
# before anything is signed, naming the file.
#
# The environment, for the staging channel (docs/release-operations.md) and its purge:
#   KEY_FILE        the name of the public key file the tree serves; default openmixer.asc. A channel of another
#                   project names its own (freereac.asc), with SERVED_KEYS_DIR=none (channel-keys.sh) and its own LABEL.
#   CHANNEL_REPO    the channel repository, owner/name (publish-debs sets it from its channel input); default
#                   Open-Mixer/open-mixer.github.io. ../publish-rpms/channel-owner.sh refuses a package of the other house
#                   organisation.
#   LABEL           the Origin and Label of every Release file; default OpenMixer (staging: OpenMixer-Staging, which
#                   the staging pin names)
#   REQUIRES_TREE   another apt tree a REQUIRES package may be served from: the real deb/ tree, for a staging publish
#                   whose packages depend on what only the real channel carries
#   SKELETON        Debian releases, space separated, that get an index even with nothing in them (with
#                   SKELETON_ARCHES, default "amd64 arm64"): a machine that adds the staging channel must find an
#                   index for its release, never a 404
#   EMPTY_OK        'true' lets <deb dir> hold no package (the purge, which only regenerates the indexes)
#   MATRIX_SET      quick or full: the set this run builds, recorded for its packages in <tree>/cells.tsv; empty
#                   records none
#   CATCH_UP        'true': a catch-up run, which fills cells a served version lacks and never writes a file the channel
#                   holds (docs/release-operations.md, "Catching a served version up"). Before anything is placed, every
#                   package of <deb dir> whose path the tree already holds is judged: an Architecture: all package is
#                   dropped from what is published, by path, and the run says so (every architecture's build makes it,
#                   and the channel serves it already); any other is refused, naming the file, and nothing is placed or
#                   signed, byte-identical or not. Only the indexes of the Debian releases that received a package are
#                   regenerated and signed again; the others keep their bytes.
#   REINDEX         the Debian releases a drop (purge-staging drop-staging.sh) removed packages from, debian/<suite>
#                   relative to the tree, space separated, with an empty <deb dir> and EMPTY_OK: as with a catch-up, only
#                   their indexes are made again and signed; the others keep their bytes, and so does the key file when it
#                   serves the same keys
#   REPUBLISH_SERVED 'true' (a merge to devel, publish-debs republish-served): the ONE devel channel devel/rolling
#                   publishes a build the moment it is built (owner 2026-12-08). PRE: the tree is <channel>/devel/rolling/deb
#                   (channel-level.sh devel), else the run is refused before anything is placed: nothing reaches staging
#                   or production this way. A package whose file name its suite holds already is the SAME build when the
#                   bytes are the served file's: kept. ANOTHER build under that name REPLACES it (said: republished) and the
#                   suite's index is made again and signed, so InRelease's checksum moves and a client refetches. POST: the
#                   Packages index of the suite lists every file of this run.
#   BUILT_COMMIT    the full commit a merge to devel built the real package from (publish-debs built-commit): recorded in
#                   <tree>/built/$BUILT_NAME/<version>.commit by ../publish-rpms/record-built.sh (BUILT_NAME: the caller's package-name, both kinds), which promote-staged reads
#   NEWEST_ONLY     'true' (staging) keeps one staged build of a version: every other <version>+git... build of a package
#                   this run publishes leaves its directory, so the index never offers the build of an earlier commit
#                   beside this one. The real tree never sets it: nothing published there is ever removed.
set -euo pipefail

tree=$(readlink -m "${1:?usage: publish-tree.sh <tree> <deb dir> [<gpg key id>]}")
src=${2:?usage: publish-tree.sh <tree> <deb dir> [<gpg key id>]}
key=${3:-}
requires=${REQUIRES:-}
# a catch-up and a drop make again only the indexes of the releases they changed; every other keeps its bytes
only_touched=${CATCH_UP:-}
declare -A touched=()
for d in ${REINDEX:-}; do
    [[ $d =~ ^debian/[a-z]+$ ]] && [ -d "$tree/$d" ] || { echo "REINDEX names '$d', not a debian/<suite> directory of the tree" >&2; exit 1; }
    touched[${d#debian/}]=1
    only_touched=true
done
# the channel's public key file: OpenMixer's by default, another channel's by KEY_FILE (a file name, no directory)
key_name=${KEY_FILE:-openmixer.asc}
case $key_name in */* | '' | . | ..) echo "KEY_FILE must be a file name, not '$key_name'" >&2; exit 1 ;; esac
# CHANGELOGS_URL is where the tree's changelogs/ directory is served; empty leaves the Release file without a Changelogs field
changelogs=${CHANGELOGS_URL:+${CHANGELOGS_URL%/}/@CHANGEPATH@_changelog}
signers=()
for k in $key; do signers+=(--local-user "$k"); done

# apt changelog for a version that is not installed yet asks the Changelogs: URL of the Release file for
# <source>_<version>_changelog under CHANGEPATH (prefix/source (a flat repository has no component)). The text is the package's own
# changelog, the one the .deb carries for apt-listchanges and for the installed version. A file already
# there is kept: a published version's changelog does not change.
place_changelog() {
    local deb=$1 pkg ver srcfield source srcver prefix dir member
    pkg=$(dpkg-deb -f "$deb" Package)
    ver=$(dpkg-deb -f "$deb" Version)
    srcfield=$(dpkg-deb -f "$deb" Source 2>/dev/null || true)
    source=${srcfield%% *}
    source=${source:-$pkg}
    case $srcfield in *"("*")"*) srcver=${srcfield#*(}; srcver=${srcver%)*} ;; *) srcver=$ver ;; esac
    srcver=${srcver#*:}
    case $source in lib*) prefix=${source:0:4} ;; *) prefix=${source:0:1} ;; esac
    dir=$tree/changelogs/$prefix/$source
    [ ! -f "$dir/${source}_${srcver}_changelog" ] || return 0
    member=$(dpkg-deb --fsys-tarfile "$deb" | tar -t | sed 's|^\./||' |
        grep -xE "usr/share/doc/$pkg/changelog(\.Debian)?\.gz" | sort | head -1 || true)
    # a package whose doc directory links to another package's carries no changelog of its own
    [ -n "$member" ] || return 0
    mkdir -p "$dir"
    dpkg-deb --fsys-tarfile "$deb" | tar -xO "./$member" | gzip -dc > "$dir/${source}_${srcver}_changelog"
    echo "changelog $source $srcver"
}

label=${LABEL:-OpenMixer}
[[ $label =~ ^[A-Za-z0-9.+-]+$ ]] || { echo "LABEL '$label' is not one word an apt pin can name" >&2; exit 1; }

mapfile -t found < <(find "$src" -name '*.deb' | sort)
[ "${#found[@]}" -gt 0 ] || [ "${EMPTY_OK:-}" = true ] || { echo "no deb under $src" >&2; exit 1; }
# a merge to devel publishes a version once: a file its suite holds already refuses the run, before anything is judged
# (a deb file name repeats across suites, so only the suite the package was built on is read)
# devel/rolling republishes (owner 2026-12-08): the same build kept, another build under a served name replaces it
if [ "${REPUBLISH_SERVED:-}" = true ]; then
    one=$("$(dirname "$(readlink -f "$0")")/../publish-rpms/channel-level.sh" devel) || exit 1
    case $tree in
        */"$one/deb") ;;
        *) echo "REPUBLISH_SERVED is for $one/deb alone, not ${tree}: nothing reaches staging or production from a merge's republish, nothing was placed" >&2; exit 1 ;;
    esac
    for f in ${found[@]+"${found[@]}"}; do
        suite=$(basename "$(dirname "$f")")
        while IFS= read -r held; do
            if cmp -s "$f" "$held"; then
                echo "kept   ${held#"$tree"/} (the same build is served already)"
            else
                rm -f "$held"
                echo "republished ${held#"$tree"/}: another build under a served name replaces it in the devel channel"
            fi
        done < <(find "$tree/debian/$suite" -name "$(basename "$f")" 2>/dev/null | sort)
    done
fi
# a package of one house organisation never goes into the other's channel (.github#224): judged on what this run would
# place, a file name the tree does not hold yet, never on what it already serves
newfiles=()
for f in ${found[@]+"${found[@]}"}; do
    [ -n "$(find "$tree" -name "$(basename "$f")" -print -quit 2>/dev/null)" ] || newfiles+=("$f")
done
"$(dirname "$(readlink -f "$0")")/../publish-rpms/channel-owner.sh" "${CHANNEL_REPO:-Open-Mixer/open-mixer.github.io}" ${newfiles[@]+"${newfiles[@]}"}
mkdir -p "$tree/debian"
for suite in ${SKELETON:-}; do
    [[ $suite =~ ^[a-z]+$ ]] || { echo "SKELETON names '$suite', not a Debian release" >&2; exit 1; }
    for arch in ${SKELETON_ARCHES:-amd64 arm64}; do mkdir -p "$tree/debian/$suite/$arch"; done
done

declare -A cells=()
declare -A mine=()
declare -A dropped=()
for f in ${found[@]+"${found[@]}"}; do
    [ "$(dirname "$(dirname "$f")")" = "${src%/}" ] || { echo "$f is not laid out <suite>/<package>.deb under $src" >&2; exit 1; }
done
# a catch-up writes no file the channel holds: arch-independent ones are dropped, any other refuses the run
if [ "${CATCH_UP:-}" = true ]; then
    clash=0
    for f in ${found[@]+"${found[@]}"}; do
        suite=$(basename "$(dirname "$f")")
        arch=$(dpkg-deb -f "$f" Architecture)
        rel=debian/$suite/$arch/$(basename "$f")
        [ -e "$tree/$rel" ] || continue
        if [ "$arch" = all ]; then
            dropped[$f]=1
            echo "dropped $(basename "$f") (catch-up: the channel serves $rel already, and a served file is never rewritten)"
        else
            echo "refused $rel: the channel serves it, and a catch-up never rewrites a served file" >&2
            clash=1
        fi
    done
    [ "$clash" = 0 ] || { echo "catch-up: the channel already serves the files above: nothing was placed or signed" >&2; exit 1; }
fi

# AN ALL PACKAGE PINNED BY ITS SOURCE IS NEVER PUBLISHED AHEAD OF AN ARCHITECTURE THE RUN DID NOT BUILD
# (Open-Mixer/.github#59). A suite is one flat index for every architecture, so an Architecture: all package is served to
# all of them, and apt takes the newest version as its candidate and never an older one to meet an exact dependency.
# When a package of the same source pins it exactly (= ${source:Version} or ${binary:Version}), every architecture of the
# suite that serves that package must have it at the pinned version: placed by this run, or already in the tree.
# Otherwise the package left behind there no longer installs (plugin-hostd 0.20.4 on amd64 against
# plugin-hostd-contract 0.20.6, all, published by a quick release built for arm64 alone). Judged only for an all package
# this run places that becomes the suite's newest, so a catch-up (which drops a served all package) and an older all
# package are never refused. Nothing is placed or signed when it refuses. The pinners are those of the run and, below, those
# the suite already serves.
src_of() { local s; s=$(dpkg-deb -f "$1" Source 2>/dev/null || true); s=${s%% *}; printf '%s' "${s:-$(dpkg-deb -f "$1" Package)}"; }
pins_exactly() { # <deb> <name> <version>: true when its Depends or Pre-Depends holds "<name> (= <version>)"
    local item n
    while IFS= read -r item; do
        item=$(tr -d ' \t' <<< "$item")
        n=${item%%(*} n=${n%%:*}
        [ "$n" = "$2" ] && [ "${item#*(}" = "=$3)" ] && return 0
    done < <(dpkg-deb -f "$1" Depends Pre-Depends 2>/dev/null | sed 's/^[A-Za-z-]*: //' | tr ',' '\n')
    return 1
}
names_below() { # <deb> <field> <name> <version>: true when the field (Breaks, Replaces) names <name> unversioned, or with a
    # bound <version> falls under ("<< V", "<= V", "= V")
    local item n op v
    while IFS= read -r item; do
        item=$(tr -d ' \t' <<< "$item")
        n=${item%%(*} n=${n%%:*}
        [ "$n" = "$3" ] || continue
        [ "$item" != "${item#*(}" ] || return 0
        v=${item#*(} v=${v%)}
        case $v in '<<'*) op=lt v=${v#<<} ;; '<='*) op=le v=${v#<=} ;; '='*) op=eq v=${v#=} ;; *) continue ;; esac
        dpkg --compare-versions "$4" "$op" "$v" && return 0
    done < <(dpkg-deb -f "$1" "$2" 2>/dev/null | tr ',' '\n')
    return 1
}
# RENAME-MARK: a served pinner whose name a package of the run, of the same suite and architecture, both Breaks and Replaces
# at its served version is superseded: apt removes it on the upgrade that takes the successor, so the all package leaves
# nothing uninstallable behind (omx-panel 0.19.1 renamed libomx-panel-store0 to libomx-panel-db0, Breaks/Replaces << 0.19.1)
superseded_in_run() { # <suite> <arch> <name> <served version>: prints the successor's name
    local p
    for p in ${found[@]+"${found[@]}"}; do
        [ -z "${dropped[$p]:-}" ] && [ "$(basename "$(dirname "$p")")" = "$1" ] && [ "$(dpkg-deb -f "$p" Architecture)" = "$2" ] || continue
        names_below "$p" Breaks "$3" "$4" && names_below "$p" Replaces "$3" "$4" || continue
        dpkg-deb -f "$p" Package; return 0
    done
    return 1
}
pin_refused=0
for q in ${found[@]+"${found[@]}"}; do
    [ -z "${dropped[$q]:-}" ] || continue
    [ "$(dpkg-deb -f "$q" Architecture)" = all ] || continue
    suite=$(basename "$(dirname "$q")")
    [ ! -f "$tree/debian/$suite/all/$(basename "$q")" ] || continue
    qname=$(dpkg-deb -f "$q" Package) qver=$(dpkg-deb -f "$q" Version) qsrc=$(src_of "$q")
    newest=1
    for other in "$tree/debian/$suite/all/${qname}"_*_all.deb; do
        [ -f "$other" ] || continue
        if dpkg --compare-versions "$(dpkg-deb -f "$other" Version)" gt "$qver"; then newest=; break; fi
    done
    [ -n "$newest" ] || continue
    # the packages of this run, of the same source and suite and at the same version, that pin it exactly: the
    # architectures the run builds each for
    declare -A pinners=()
    for p in ${found[@]+"${found[@]}"}; do
        [ "$(basename "$(dirname "$p")")" = "$suite" ] || continue
        parch=$(dpkg-deb -f "$p" Architecture)
        [ "$parch" != all ] && [ "$(dpkg-deb -f "$p" Version)" = "$qver" ] && [ "$(src_of "$p")" = "$qsrc" ] || continue
        pins_exactly "$p" "$qname" "$qver" || continue
        pname=$(dpkg-deb -f "$p" Package)
        pinners[$pname]="${pinners[$pname]:-} $parch"
    done
    for pname in $(printf '%s\n' "${!pinners[@]}" | LC_ALL=C sort); do
        left=()
        for archdir in "$tree/debian/$suite"/*/; do
            a=$(basename "$archdir")
            [ "$a" != all ] || continue
            # an architecture that never served the pinning package has nothing to leave behind
            compgen -G "$archdir${pname}_*_$a.deb" >/dev/null || continue
            case " ${pinners[$pname]} " in *" $a "*) continue ;; esac
            [ ! -f "$archdir${pname}_${qver#*:}_$a.deb" ] || continue
            left+=("$a")
        done
        [ "${#left[@]}" -gt 0 ] || continue
        echo "refused $(basename "$q") in debian/$suite: $pname pins it exactly (= $qver); this run built $pname $qver for${pinners[$pname]} and not built for ${left[*]}, where debian/$suite serves $pname, so apt would offer $qname $qver there and no $pname it serves installs with it. Build every architecture of the suite that serves $pname (the full matrix, or a quick set that covers them)" >&2
        pin_refused=1
    done
    # served pinners (Open-Mixer/.github#61): the arch packages the tree already serves for this suite, of the same source,
    # whose newest build pins the all package's CURRENT version (the newest the suite serves now) exactly. The run may not
    # carry them at all (an all package published alone), so they are read from the pulled tree's .deb files: the channel
    # pull of a catch-up keeps metadata, an ordinary one drops it. Where the run builds no such package, apt takes this
    # all package as candidate and the served pinner no longer installs.
    # BEGIN served-pinners
    cur=
    for other in "$tree/debian/$suite/all/${qname}"_*_all.deb; do
        [ -f "$other" ] || continue
        ov=$(dpkg-deb -f "$other" Version)
        if [ -z "$cur" ] || dpkg --compare-versions "$ov" gt "$cur"; then cur=$ov; fi
    done
    if [ -n "$cur" ]; then
        declare -A sleft=()
        for archdir in "$tree/debian/$suite"/*/; do
            a=$(basename "$archdir")
            [ "$a" != all ] || continue
            declare -A newest_of=()
            for s in "$archdir"*_"$a".deb; do
                [ -f "$s" ] && [ "$(src_of "$s")" = "$qsrc" ] || continue
                sn=$(dpkg-deb -f "$s" Package)
                if [ -z "${newest_of[$sn]:-}" ] || dpkg --compare-versions "$(dpkg-deb -f "$s" Version)" gt "$(dpkg-deb -f "${newest_of[$sn]}" Version)"; then
                    newest_of[$sn]=$s
                fi
            done
            for sn in "${!newest_of[@]}"; do
                # the run's own pinners were judged above
                [ -z "${pinners[$sn]:-}" ] || continue
                pins_exactly "${newest_of[$sn]}" "$qname" "$cur" || continue
                sv=$(dpkg-deb -f "${newest_of[$sn]}" Version)
                if by=$(superseded_in_run "$suite" "$a" "$sn" "$sv"); then
                    echo "superseded $sn $sv in debian/$suite/$a: this run's $by breaks and replaces it, so $qname $qver leaves nothing uninstallable there"
                    continue
                fi
                sleft[$sn]="${sleft[$sn]:-} $a"
            done
            unset newest_of
        done
        for sn in $(printf '%s\n' "${!sleft[@]}" | LC_ALL=C sort); do
            [ -n "$sn" ] || continue
            echo "refused $(basename "$q") in debian/$suite: the suite serves $sn pinning $qname exactly (= $cur) for${sleft[$sn]} and this run builds no $sn for them, so apt would offer $qname $qver there and the served $sn no longer installs. Build every architecture of the suite that serves $sn (the full matrix, or a quick set that covers them)" >&2
            pin_refused=1
        done
        unset sleft
    fi
    # END served-pinners
    unset pinners
done
[ "$pin_refused" = 0 ] || { echo "an all package would be published ahead of an architecture this run did not build: nothing was placed or signed" >&2; exit 1; }

for f in ${found[@]+"${found[@]}"}; do
    [ -z "${dropped[$f]:-}" ] || continue
    suite=$(basename "$(dirname "$f")")
    arch=$(dpkg-deb -f "$f" Architecture)
    dest=$tree/debian/$suite/$arch
    mkdir -p "$dest"
    cells[$suite/$arch]=1
    if [ -f "$dest/$(basename "$f")" ]; then
        echo "kept   $(basename "$f") (already published; a changed build needs a new version)"
    else
        install -m 0644 "$f" "$dest/"
        mine[$dest/$(basename "$f")]=1
        touched[$suite]=1
        echo "placed $(basename "$f") in debian/$suite/$arch"
    fi
    [ "${NEWEST_ONLY:-}" = true ] || continue
    pkg=$(dpkg-deb -f "$f" Package)
    ver=$(dpkg-deb -f "$f" Version)
    case $ver in *+git*) ;; *) continue ;; esac
    for old in "$dest/${pkg}_${ver%%+git*}+git"*.deb; do
        [ -f "$old" ] && [ "$(basename "$old")" != "$(basename "$f")" ] || continue
        rm -f "$old"
        echo "dropped $(basename "$old") from debian/$suite/$arch (an earlier staged build of ${ver%%+git*})"
    done
done

# the real package of a merge to devel names no commit: the commit that built it is recorded beside it (.github#289)
if [ -n "${BUILT_COMMIT:-}" ]; then
    [ -n "${BUILT_NAME:-}" ] || { echo "BUILT_COMMIT needs BUILT_NAME, the package-name the record is written under" >&2; exit 1; }
    "$(dirname "$(readlink -f "$0")")/../publish-rpms/record-built.sh" "$tree" "$BUILT_COMMIT" "$BUILT_NAME" ${found[@]+"${found[@]}"}
fi

if [ "${CATCH_UP:-}" = true ] && [ "${#mine[@]}" = 0 ]; then
    echo "catch-up: nothing was left to place (every package is served already): nothing was signed" >&2
    exit 1
fi

# The previous index of <suite dir>, as "<sha256> ./<arch>/<file>" lines, when its InRelease carries a good
# signature by a key of <keyring> and the Packages beside it is the one that InRelease names. Nothing otherwise.
vouched() {
    local dir=$1 keyring=$2 release want got
    [ -f "$dir/InRelease" ] && [ -f "$dir/Packages" ] || return 0
    release=$(mktemp)
    # gpgv exits non-zero when one of the signatures is by a key it lacks (an index with a signature by a key outside the keyring): read its status
    { gpgv --status-fd 3 --keyring "$keyring" --output "$release" "$dir/InRelease" 3>&1 1>/dev/null 2>/dev/null || true; } |
        awk '/BADSIG/ {b = 1} /VALIDSIG/ {g = 1} END {exit !(g && !b)}' || { rm -f "$release"; return 0; }
    want=$(awk '/^SHA256:/ {s = 1; next} /^[^ ]/ {s = 0} s && $3 == "Packages" {print $1}' "$release")
    rm -f "$release"
    got=$(sha256sum < "$dir/Packages" | cut -d' ' -f1)
    [ -n "$want" ] && [ "$want" = "$got" ] || return 0
    awk '/^Filename:/ {f = $2} /^SHA256:/ {h = $2} /^$/ {if (f != "" && h != "") print h, f; f = ""; h = ""}
        END {if (f != "" && h != "") print h, f}' "$dir/Packages"
}

if [ -n "$key" ]; then
    # vouched() reads the previous index with gpgv; without it every package of the channel would look unvouched
    command -v gpgv >/dev/null || { echo "gpgv is not installed: the channel's signed index cannot be read, so nothing can be vouched for and nothing was signed" >&2; exit 1; }
    # the key file is the channel's to write: it is read only if every primary in it, and every key this run signs
    # with, is on the list committed in this repository (channel-keys.sh)
    "$(dirname "$(readlink -f "$0")")/../import-gpg-key/channel-keys.sh" pinned "$tree/$key_name" $key ||
        { echo "the channel's key file is not one this repository pins: nothing was signed" >&2; exit 1; }
    keyring=$(mktemp)
    { "$(dirname "$(readlink -f "$0")")/../import-gpg-key/channel-keys.sh" emit "$tree/$key_name"; gpg --batch --armor --export $key; } |
        gpg --batch --yes --dearmor > "$keyring"
    refused=0
    for suitedir in "$tree"/debian/*/; do
        [ -d "$suitedir" ] || continue
        index=$(vouched "${suitedir%/}" "$keyring")
        while IFS= read -r f; do
            [ -z "${mine[$f]:-}" ] || continue
            rel=./${f#"${suitedir}"}
            if ! grep -qxF "$(sha256sum < "$f" | cut -d' ' -f1) $rel" <<< "$index"; then
                echo "refused ${f#"$tree"/}: in the channel, not placed by this run, and not in its suite's signed index" >&2
                refused=1
            fi
        done < <(find "$suitedir" -name '*.deb' | sort)
    done
    rm -f "$keyring"
    [ "$refused" = 0 ] || { echo "the channel holds packages this run did not place and cannot vouch for: nothing was signed" >&2; exit 1; }
fi

# every package of the tree, so a release published before the Changelogs field existed gets its file too
while IFS= read -r f; do place_changelog "$f"; done < <(find "$tree/debian" -name '*.deb' | sort)

for cell in "${!cells[@]}"; do
    # an Architecture: all package installs beside the arch cells, which hold the required libraries
    [ "${cell##*/}" = all ] && continue
    for pkg in $requires; do
        compgen -G "$tree/debian/$cell/${pkg}_*.deb" >/dev/null ||
            { [ -n "${REQUIRES_TREE:-}" ] && compgen -G "$REQUIRES_TREE/debian/$cell/${pkg}_*.deb" >/dev/null; } ||
            { echo "debian/$cell holds no $pkg: publish it first (workflow mod-host-protocol-deb of Open-Mixer/.github)" >&2; exit 1; }
    done
done

for suitedir in "$tree"/debian/*/; do
    suite=$(basename "$suitedir")
    if [ "$only_touched" = true ] && [ -z "${touched[$suite]:-}" ]; then
        echo "kept index debian/$suite (nothing placed or dropped there)"
        continue
    fi
    (
        cd "$suitedir"
        rm -f Packages Packages.gz Release InRelease Release.gpg
        archs=$(find . -mindepth 1 -maxdepth 1 -type d -printf '%f\n' | sort | tr '\n' ' ')
        apt-ftparchive packages . > Packages
        gzip -9nk Packages
        release=$(mktemp)
        apt-ftparchive \
            -o APT::FTPArchive::Release::Origin="$label" -o APT::FTPArchive::Release::Label="$label" \
            -o APT::FTPArchive::Release::Suite="$suite" -o APT::FTPArchive::Release::Codename="$suite" \
            -o APT::FTPArchive::Release::Architectures="${archs% }" \
            release . > "$release"
        # where apt changelog finds the changelog of a version it has not installed (place_changelog)
        if [ -n "$changelogs" ]; then
            sed -i "/^Architectures:/a Changelogs: $changelogs" "$release"
        fi
        cat "$release" > Release
        rm -f "$release"
        if [ -n "$key" ]; then
            gpg --batch --yes --armor --detach-sign "${signers[@]}" --output Release.gpg Release
            gpg --batch --yes --clearsign "${signers[@]}" --output InRelease Release
        fi
    )
    echo "index debian/$suite"
done

# POST of a republish into devel/rolling: the suite's Packages lists every file of this run
if [ "${REPUBLISH_SERVED:-}" = true ]; then
    for f in ${found[@]+"${found[@]}"}; do
        suite=$(basename "$(dirname "$f")")
        held=$(find "$tree/debian/$suite" -name "$(basename "$f")" -print -quit 2>/dev/null)
        [ -n "$held" ] || { echo "POST: $(basename "$f") is not in debian/$suite after the publish" >&2; exit 1; }
        grep -qx "Filename: ./${held#"$tree/debian/$suite/"}" "$tree/debian/$suite/Packages" ||
            { echo "POST: ${held#"$tree"/} is in the tree but debian/$suite/Packages does not list it" >&2; exit 1; }
    done
fi

# the key file is what the channel served plus every key that signed the index (channel-keys.sh)
if [ -n "$key" ]; then
    keyfile="$tree/$key_name"
    # a catch-up or a drop keeps the key file's bytes when it already serves the same keys: only a new key changes it
    [ "$only_touched" = true ] && [ -s "$keyfile" ] && cp "$keyfile" "$keyfile.keep"
    "$(dirname "$(readlink -f "$0")")/../import-gpg-key/channel-keys.sh" serve "$keyfile" "$key"
    if [ -f "$keyfile.keep" ]; then
        if [ "$(gpg --batch --with-colons --import-options show-only --import < "$keyfile.keep" 2>/dev/null | awk -F: '/^fpr:/ {print $10}' | sort)" = \
            "$(gpg --batch --with-colons --import-options show-only --import < "$keyfile" 2>/dev/null | awk -F: '/^fpr:/ {print $10}' | sort)" ]; then
            mv "$keyfile.keep" "$keyfile"
        else
            rm -f "$keyfile.keep"
        fi
    fi
fi

# which cells every package and version of the tree has, and the set (quick or full) this run published: the channel
# page and a final release's dependency check read it (release-matrix/cells.sh)
"$(dirname "$(readlink -f "$0")")/../release-matrix/cells.sh" deb "$tree" "$src"
