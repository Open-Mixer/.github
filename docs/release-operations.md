<!-- SPDX-License-Identifier: GPL-3.0-or-later
     Copyright (C) 2026 Pau Aliagas <linuxnow@gmail.com> -->
# Release operations

What a caller of `build-rpm.yml` and `build-deb.yml` must grant, and how the parts that only run on a real
release are tested.

## What the calling release.yml grants

A called workflow cannot raise the token of its caller; the `permissions:` inside the reusable workflow only
narrow it. The calling `release.yml` therefore carries, at the top level or on the job that calls the shared
workflow:

```yaml
permissions:
  contents: write   # the GitHub release and its assets
  issues: write     # the issue opened when a release ends without packages
```

Without `issues: write` the `report-failure` job still runs, and ends in an error naming the missing permission
instead of a silent miss.

## A release whose own checks are red

`build-rpm.yml` and `build-deb.yml` report each version tag of a public repository to our hosts, green or red, also when their
own `preflight` job is red. A `release.yml` that has jobs of its own before the builds adds `release-stopped.yml` after them: when
one of those jobs is red GitHub skips the builds and their reports, and this workflow sends the red report in their place, with
the names of the jobs that stopped them.

```yaml
  stopped:
    needs: [check, samepass, rpm, deb]   # every job before the builds, and the builds
    if: ${{ !cancelled() }}
    uses: Open-Mixer/.github/.github/workflows/release-stopped.yml@openmixer-v1
    with:
      needs: ${{ toJSON(needs) }}
```

## Artifact retention

The organisation's Actions artifact storage is a quota shared by every repository, so a pull-request or lane run must not
hold its artifacts for weeks. Every `upload-artifact` in these workflows sets `retention-days` explicitly, and always with
the one expression form

    retention-days: ${{ (startsWith(github.ref, 'refs/tags/') || <release condition>) && 30 || 2 }}

A release run keeps 30 days; every other run (pull request, lane, dry-run dispatch) keeps 2. The release condition is
the workflow's own sign that it publishes: `inputs.publish` (and `inputs.staged` in build-rpm.yml and build-deb.yml)
where the workflow has them, the tag push in promote-staged.yml, and the tag alone in release-package.yml. A
reusable workflow reads the caller's `github.ref`, so a caller changes nothing. A repository that calls these and
uploads its own artifacts uses the same form with its own release condition.

## Secrets

| Secret | Used for |
| --- | --- |
| `PAGES_TOKEN` | pushing the packages to the Pages repository |
| `OPENMIXER_PACKAGES_SIGNING_KEY`, `RPM_GPG_KEY`, `RPM_GPG_PASSPHRASE` | signing the packages and the index |
| `SITE_GPG_KEY` | signing the commits to the channel |
| `DISPATCH_TOKEN` | the `repository_dispatch` that tells the worker image build about a new package |

`DISPATCH_TOKEN` is the token meant for the dispatch. When it is unset, `PAGES_TOKEN` is tried and the job says
so in a notice; what `PAGES_TOKEN` may do on the dispatch repository is not recorded, so a refusal there is
expected. With neither token the job skips with a notice. The job is `continue-on-error` while nothing listens
for the event, so it never turns a published release red.

`verify-install: false` skips the clean-container install check. The release is then not proven installable,
and the dispatch goes out on the publish alone.

## The installability gate

No release may leave a package of the channel uninstallable. `channel-installability` builds the channel as it
would be after the release, the published index plus the new packages, and asks the package manager's own solver,
on the newest version of each package, as apt installs it (apt does not go back to an older version, so a library
published alone above its consumers' ceiling breaks them although the old library is still in the tree):

- DEB: `dose-debcheck` over each Debian release and architecture the channel serves, the Debian release (main,
  updates, security) as background, before and after. A package installable before and not after is red, named
  with the dependency that is not met.
- RPM: `dnf repoclosure --newest` over each Fedora release and architecture, the same way.
- Ceilings (R-107): every dependency between our own packages that a new package declares has a floor and a
  ceiling, and a new version outside the range a published consumer declares is red, naming the consumer: release it
  in the same pass.
- Newest: each of our packages is installed by itself on a clean machine (`apt-get -s install`, `dnf install
  --assumeno`), and it and every one of our packages it pulls in must resolve to the newest version published. dnf
  backtracks: in the middle of a pass it can take an old build that declares no ceiling (plugin-hostd 0.17.0, which
  asks only for protocol 0.2.0 or later) and install it beside the new library, so repoclosure passes while the user
  silently gets old packages. A fallback the release brings is red, named with dnf's or apt's own reason.
- Hygiene: every published build, old ones included, whose dependencies on our own packages have no floor and
  ceiling is flagged (`HYGIENE:`), so it can be removed from the index or superseded. It is reported, not red.

It runs before anything is signed: inside `publish-debs` and `publish-rpms` (on the tree they pulled, or the served
channel in a dry run), and in `release-c-lib.yml` between the build of both kinds (`stage: build`) and the publish
of either (`stage: publish`). A package released by another repository in the same pass is named in `same-pass`; a
breakage it causes or suffers is then reported, not red, and its own release is checked when it publishes. A package
already uninstallable before the release is reported as a warning. An architecture the run built no binary for (a
dry run, or a release of the quick set on the cells outside it) takes the binaries built on another architecture as
released in the same pass (`--unbuilt-arch-pass`): the full release builds them; the architectures the run built
are judged strictly (`tests/quick-unbuilt-pass.sh`). A staged publish (`staging: true`) lands in the staging channel, which no client installs from by default, and is not checked. Exit 2 means the measurement could not be taken,
and is not a pass.

`tests/channel-installability.sh ceiling|deb|rpm` proves each arm on a throwaway channel, offline. To check a
release by hand against the live channel: `.github/actions/channel-installability/run.sh deb <dir of <suite>/*.deb>`
in a Debian container, or `run.sh rpm <dir of rpms>` in a Fedora one.

## The lost-race retry of channel-push

Two releases that publish to the same Pages repository can race for the tip of its branch. `channel-push`
repeats a push that lost on the new tip: it resets the checkout, assembles the tree again, signs a new commit
and pushes. The GitHub release assets are copied from the tree after the push, so they are the bytes the
channel serves.

### Local test

`tests/channel-push-race.sh` runs the real push step of the action against a bare git remote whose first push
loses the race to another publish. It checks that the remote ends with both publishes and a signed commit on
top, and that the same race fails the step when no rebuild command is given. It runs in CI as
`channel-push-race`. To sabotage-verify it, change the loop condition in `channel-push/action.yml` so it
always gives up: the test goes red.

### Forced race on a real release

Use a throwaway Pages repository, never the live channel.

1. Make a repository with a `release.yml` that calls the shared workflows with `target-repo` set to the
   throwaway Pages repository, and a small package in it.
2. Push two tags of two packages (or of the rpm and the deb workflows) within a few seconds of each other, so
   both reach `channel-push` together. To make the collision certain, add a short `sleep 40` to a copy of the
   first package's build job so the second one pushes first.
3. In the log of the later run look for `the push to ... lost a race (attempt 1 of 6)`, then
   `published <tag> to ...`.
4. In the Pages repository check that `git log` holds both publishes, that each commit is signed, and that the
   repodata or `InRelease` lists both packages.
5. Download an RPM or DEB from the GitHub release of the retried run and compare its sha256 with the file the
   channel serves.

## Publish only by tagging

Nothing reaches the channel root (the Pages repository), npm or a GitHub release except from a tag push. A run by hand
(`workflow_dispatch`) may build and dry-run, never publish, and no workflow has a `publish` input to switch that on.
Re-running a failed tag run keeps its event `push`, so it still publishes.

The rule is decided by EXACT MATCH, never by evaluating an expression (`tests/publish-only-by-tag.sh`, run by ci.yml,
which proves itself first on planted trees: every way of publishing red, the allowed shapes green):

1. A job with a publishing step carries the job-level `if:` that is exactly
   `github.event_name == 'push' && startsWith(github.ref, 'refs/tags/')` (whitespace and the `${{ }}` aside). An extra
   `||` or `&&`, `always()`, an input, or the condition on a step instead of the job is refused, by job name. A step
   publishes by what it does (`gh release`, `npm publish`, an upload, `curl -T`, a POST or PUT to a releases or uploads
   API, any `git push`, a `gh api` write, the channel push helper, or a composite action that contains one), not by its
   name. That is why a job that must also wait on the outcome of jobs that may be skipped has a gate job beside it
   (`publish-go`, `release-go`, `notify-go`) holding those conditions, and the publishing job needs the gate.
2. What is not publishing, by proof: a push whose `what` is a literal path under `staging/` (no expression, no `..`,
   no `//`): the stage builds and the purge of staging. By the owner's staged release cadence rule they feed the next
   layer and are not the release channel consumers install from. And a call of a composite action whose publishing
   steps carry one of the three canonical sign gates, when the caller gives it a literal `sign: 'false'` (the dry run,
   an unsigned tree) or `staging: 'true'` with the staging gate. Any expression where a literal is needed is not a
   proof and the job needs the exact tag condition.

So `build-rpm.yml` and `build-deb.yml` have `publish-release` (the tag condition alone, sign true, staging false), and
`publish`, which stages (`staged: true`, `staging: 'true'`) or assembles the unsigned tree (`sign: 'false'`). The package
workflows (surge-xt, pugl-nanovg, clap, rncbc-v1, mod-host-protocol), `release-package.yml` and `promote-staged.yml` have
a publishing job under the tag condition and a `-dry-run` job beside it under its negation. Limit: a script of the
repository itself (not of an action directory) that does the `git push` or the upload is invisible to the gate; the
shared workflows have none, and a caller repository's own scripts are not scanned (Open-Mixer/.github#132).

`publish-fedora.yml` and `publish-freereac.yml` are removed: they republished an existing tag by hand, which this
rule forbids. A new Fedora release gets the packages by re-running the tag run of each repository (in dependency
order, omx-contract first, since each build takes its BuildRequires from the channel's tree of its own Fedora
release), or by a new version tag. The preflight refuses a version the channel already serves, but only in the
trees the release publishes into, so a version served for fc44 does not block its first fc45 publish.

## The three channel levels

**RULED (owner, 2026-11-27, .github#319):** three channel levels, `devel/<wave>` -> `staging` -> production (the
channel root), the same bytes promoted up. One shared staging channel made every wave run serially: a wave's coordinated
bump reached another wave's CI mid-run, and a wave built for the quick set alone was visible to every host half-built.

| Level | Tree in the channel | dnf (`priority`) | apt (`Pin-Priority`, label) | Filled by |
| --- | --- | --- | --- | --- |
| devel/`<wave>` | `devel/<wave>/rpm`, `devel/<wave>/deb` | `openmixer-devel*`, 5 | 650, `OpenMixer-Devel` | the wave's lines (a merge to devel, or a staged run with `channel-level`) |
| staging | `staging/rpm`, `staging/deb` | `openmixer-staging*`, 10 | 600, `OpenMixer-Staging` | a promotion of a wave's bytes (`promote-wave.yml`: a DONE wave, or one proven line with `packages`), never a build |
| production | `rpm/`, `deb/` | `openmixer*`, dnf's default 99 | 500, `OpenMixer` | release tags and `promote-staged.yml` (consumer evidence) |

`<wave>` is `[a-z0-9-]+`, the wave's name. `.github/actions/publish-rpms/channel-level.sh` is the one place
that names a level's tree (`tree <kind> <level>`), its wave (`wave <level>`) and its dnf repository file (`repo-file`,
`packaging/devel/openmixer-devel.repo.in` with the wave written in); it refuses any other level before a path is joined.
Each tree carries its own signed metadata and its own `cells.tsv`.

**Publishing into a wave.** `build-rpm.yml` and `build-deb.yml` take `channel-level` (empty or `staging`: the staging
channel, today's behaviour; `devel/<wave>`: that wave's channel). A merge to devel with no input reads the calling
repository's variable `OMX_DEVEL_CHANNEL`, which the coordinator's wave tool sets for a wave's line; so does a pull
request into devel, which builds against the wave's tree as its merge will (a pull request into main never reads it,
.github#329). `add-openmixer` reads no repository variable (as `check-matrix`): a repository's own `ci.yml` passes it to
`add-openmixer` `devel-channel` itself on a pull request into devel. The preflight's
level step validates it (never on a tag or a release) and hands `devel-channel` to every job: the staged publish passes
`channel-level: devel/<wave>` to `publish-rpms` / `publish-debs`, which write `devel/<wave>/<kind>` alone (their
`push-devel` step, gated by exactly `inputs.sign == 'true' && inputs.channel-level != ''`, commits that one path; the
staging and real pushes do not run with a level set); the build, the install check and the version checks
(`release-preflight` `channel-level`, `already-served.sh` `DEVEL_TREE`) read the wave's tree beside staging, and never
another wave's. A staged install check of a wave insists the package came from `openmixer-devel*`.

**Build once (owner 2026-11-24/27).** A version is built once, by its wave's line, into `devel/<wave>`; staging and the
channel root receive those bytes by copy. A merge to devel outside a wave (the repository's `OMX_DEVEL_CHANNEL` unset:
no wave holds it, or its line's run has ended) builds and publishes nothing: `release-preflight` answers `skip=true`
with a notice before it reads the channel. Before this, such a merge built the version again into staging, with other
bytes than the wave's copy, and the wave's promotion refused every file of it (libdiginet 0.1.11: libdiginet run
46159610686 built it into staging after line 2 of devel-wave-2026-11-28-n4 had built it into the wave; promote-wave run
46165668682 refused it). `tests/release-preflight-served.sh` holds the rule, sabotaged.

**Reading a wave.** `add-openmixer` `devel-channel: <wave>` (or `devel/<wave>`) adds the wave's tree above staging, and
staging with it (`add-staging.sh` `LEVEL=devel/<wave>`). A wave's tree never published yet (its first line) is skipped
with a notice; a published tree without this machine's index fails. A development picks its base level by what it adds:
the real channel alone, staging, or a wave.

**A wave one step behind another.** A wave that builds on a wave not yet promoted reads that wave's tree as its BASE:
`add-openmixer` `devel-base: <wave> ...` (needs `devel-channel`) adds each base wave below the wave's own tree and RANKED
WITH STAGING BY VERSION (`add-staging.sh` `BASE=true`: dnf ids `openmixer-base-<wave>[-noarch]` at staging's priority 10,
below the wave's 5; apt a sources file of its own under the devel pin, 650, and staging's pin raised to 650 beside it, so
the higher version wins; a wave's line raises its version above its base's). A base never outranks a higher version in
staging (devel wave n4, 2026-11-30: a base's 0.1.4 won over staging's 0.1.5 at pin 650 over 600). The build workflows read the repository's `OMX_DEVEL_BASE` (space-separated
`devel/<wave>`) only where they read `OMX_DEVEL_CHANNEL`, and the level step refuses a base that is not
`devel/[a-z0-9-]+` or names the wave itself; `devel-chain.sh` `DC_BASE_CHANNEL` sets and clears it beside
`OMX_DEVEL_CHANNEL`. Nothing is ever published to a base. Once the base wave is promoted and its tree removed, a base that
serves nothing is skipped with a notice, and the wave reads staging, where the promoted bytes now are.

**Promoting a wave.** `promote-wave.yml` (dispatch, `wave: <wave>`) runs `actions/promote-wave` per kind: the wave's
packages and `built/` records are copied to the same paths under `staging/<kind>`, staging's `cells.tsv` takes the
wave's rows (with their set), and staging's metadata is regenerated and signed by the tree scripts. Before anything is
copied, a path staging already holds with other bytes is refused, naming it, and the wave's tree is vouched for on a
scratch copy (an rpm by its signature, a deb by the wave's signed index). The same bytes at the same path are kept, so a
promotion runs again safely; afterwards every promoted file is compared with its source. Nothing outside `staging/<kind>`
is written. The coordinator dispatches it once a wave is DONE.

**Promoting one proven line.** `packages: <names>` promotes one line of a wave, not the whole wave: only the packages
whose name or source package's name is listed, their `cells.tsv` rows and the build records `built/<name>/` move, with
the same refusals and the same byte comparison (`promote-wave.sh` `PROMOTE_PACKAGES`). A wave's continuous
promotion dispatches it for each line once that line is proven, so upper-layer lanes read that layer from staging
at once. A line names both kinds' packages (rpm `libomx-domain-devel`, deb `libomx-domain-dev`): a name only the other
kind's tree of the wave holds is named `no <kind> of <name> in the wave`, not refused; a name that matches on no kind is
refused by name. The whole wave
promoted later keeps those bytes.

**A version built twice (before build once).** Staging's build was published first and a published file is never
replaced: staging's is kept. `keep-staging: <name>=<version> ...` leaves every file of the wave of that name and
version, its build record and its `cells.tsv` rows out of the promotion and reports each `superseded`, by path; a kept
package staging does not hold is refused. A token names a source package and version, and each kind matches it by the
source name it records (rpm: the source rpm, `built/<name>/`; deb: the `Source` field, `built/<name>/`), so
`libdiginet=0.1.11` keeps the deb files built from source libdiginet whatever their binary names. A kind holding no
package of that source (a wave that built no deb of it) is named `no <kind> of <name> in the wave` and promotes the
rest, as long as the other kind's tree holds that version; a token that matches on no kind, or a version a kind does
not hold of a source it holds, is refused. Every other clash still refuses. The wave's copy
stays in `devel/<wave>` until the wave's tree is removed; consumers of staging get staging's build of the version.

**Gates.** `tests/devel-channel-publish.sh` (a wave's publish writes nothing outside `devel/<wave>`, its own
`cells.tsv`, the client priorities, the refused levels), `tests/promote-wave.sh` (same bytes, refusals, idempotence),
`tests/devel-push-staging.sh` (a wave's version check), `tests/staging-channel.sh` (the three pushes, by exact match)
and `tests/publish_only_by_tag.py` (`SIGN_DEVEL`: a devel push is not a release). Every caller's `public-sources-check.yml` runs `devel-base-check`: a step passing
`devel-channel` to `add-openmixer` without `devel-base` (the same expression with `vars.OMX_DEVEL_BASE`) is refused by name,
and in a repository with a devel branch so is a step passing neither; it refuses only where the run's target branch is
devel and reports a notice elsewhere, so a main is never red (`tests/devel-base-check.sh`).

## Republishing a version

Owner ruling of 2026-12-07: devel can always take the same version again, and testing and production can while nobody
has used it. A version is what the raise tool declares once; a PUBLISH of it is one more BUILD NUMBER under it.

- **The build number.** One more than the highest build number any level of the channel holds for the version (the
  root, `staging/`, `devel/...`), 1 for a new version: `publish-rpms/build-number.sh`, the one assignment. It is the rpm
  Release's leading integer, read by a spec whose Release is edited once to
  `Release: %{?omx_build}%{!?omx_build:1}%{?dist}` (`build-rpm.sh -b` passes `--define "omx_build <n>"`), and the deb
  revision (`render-changelog.sh -b` writes the top entry at `<version>-<n>` from build 2 on; build 1 keeps the declared
  version). A republish is a NEW file name, so every host that holds build 1 upgrades to build 2 by its ordinary
  `dnf upgrade` or `apt upgrade`, a published file is still never rewritten, and two packages never share one name. The
  raise tool never touches the build number. `record-built.sh` records `built/<name>/<version>-<n>.commit` per build
  number and keeps `<version>.commit` at the newest.
- **Devel republishes always.** A merge to devel over a served version builds and publishes the next build number when a
  path that can change a package changed since the recorded build, or when that cannot be judged
  (`package-paths/served-change.sh` exit 4). It publishes nothing only when the recorded build is the merge's own commit or
  exempt paths alone changed, and says so in one notice ("v<version> build <n> is the tree at <sha>: nothing to publish");
  never a silent skip. No USE is asked on devel, and a devel host's install freezes nothing.
- **USE.** `<tree>/used/<name>/<version>.tsv`, beside `built/`, one tab-separated line per use: kind, when, who, exact (the
  NEVRA), evidence. Three kinds, each written by the step that sees it: `build` (a consumer's build installed it),
  `promote` (a promotion set named it), `install` (a fleet host installed it). `record-use` is the one writer (the
  action, and `record-use.sh` beside it); a use that cannot be recorded is red by name and stops ("USE not recorded"),
  never a warning. `release-preflight/used.sh` is the one reader: exit 0 used, quoting each line, 1 unused, 2 NOT MEASURED
  (no tree, a malformed line), never a pass. The one-time backfill (`record-use/backfill-use.sh`) marks every version the
  channel root serves as used, staging's only where a done wave's proof names it, and devel's never.
- **Testing and production republish only while unused.** A tag release of a version the channel root serves reads its
  `used/` record there: unused, it publishes the next build number; used, it is refused quoting every use, and the fix is
  a newer version. A promotion into staging (`promote-wave.sh`) refuses, as a set, a package of a version used at staging
  or at the root; a promotion to the root (`promote-staged`) refuses a new build of a version used there. Each USE line of
  a wave goes up with its bytes.
- **`REFUSE_SERVED`** of both `publish-tree.sh` keeps refusing a file name the channel holds: with build numbers it is the
  guard that a republish is never an overwrite, reached only by a wrong build number.

## The staging channel of a release wave

A release wave publishes inner layers before the outer ones build on them. Inside the wave, a layer does not wait
for the real channel: its staged run publishes to the staging channel, and the next layer builds, verifies and
install-tests against it. The real channel gets the whole set once, in the wave's release pass, from the `v<version>`
tags. The staging channel is per wave and is purged after the pass.

**RULED (owner, 2026-11-23, .github#233):** "the TESTING channel publishes only the
TESTED platforms — Fedora 45 x86_64 (the stage box's platform) and Zynthian (Debian trixie arm64) — as soon as their
tests pass; every other cell of the matrix goes to the real channel only when all tests pass (the tag release)." The
tested platforms are the quick set (`.github/actions/release-matrix/quick.txt`, "The quick set and the full matrix"),
written once there. So a staged run builds and publishes the quick set by default: `matrix.sh` refuses a staged run
whose caller's matrix holds no quick cell, and takes the quick set whatever `OMX_RELEASE_MATRIX` says. **Superseded for
promotion candidates (owner's build-once ruling, 2026-11-24; .github#273):** a staged run whose caller passes
`matrix: full` explicitly builds the full matrix, so the promotion finds every release and architecture it promotes
and its staging publish takes every architecture of the releases it built (`staged-cells.sh` reads the run's
`MATRIX_SET`; the deb skeleton adds the architectures built); the staging publish (`publish-rpms`, `publish-debs` with `staging: 'true'`) refuses a
package of a cell outside the run's set, and the staging deb tree's skeleton is the set's architectures. `tests/release-matrix.sh`
and `tests/staged-cells.sh` hold the guards, each sabotaged.

**Superseded for every staged run (owner ruling 2026-11-26: every package in the full matrix).** A staged run, and a
`workflow_dispatch`, whose caller passes no `matrix` build the FULL matrix (what `OMX_RELEASE_MATRIX` says, full
when it is unset); the quick set only when the variable or an explicit `matrix: quick` says so. The quick default
staged trixie arm64 and fc45 x86_64 alone, and every amd64 consumer of the next layer failed to install, one layer at a
time (plugin-hostd#326 fixed one caller; this fixes them all here). `tests/release-matrix.sh` renders it.

**The full matrix is declared once**, in `.github/actions/release-matrix/full.txt` (fc45 x86_64 and aarch64, trixie
amd64 and arm64). `tests/arch-coverage.sh` holds the shared defaults (`fedora-versions`, `suite-matrix`,
`arch-matrix` of build-rpm.yml and build-deb.yml, `rpm-arches` and `deb-arches` of check-matrix) and `quick.txt` to it,
and `tools/arch-coverage.py <repo dir>...` renders every publishing run of a caller (a merge to devel, a tag, a staged
dispatch at its input defaults) through these workflows and names, ARCH-NARROW, each one that builds fewer cells: an
`arch-matrix` literal, a `matrix` input defaulting to quick, a job building its own packages for one architecture, a
`release-matrix.json` or `packaging/release-arches` declaring fewer. Run it over the release set's checkouts before a
wave: `python3 tools/arch-coverage.py ../omx-dsp ../plugin-hostd ...`.

### A merge to devel publishes the real package to staging

**RULED (owner, 2026-11-25, .github#289):** development happens in devel. A merge to devel builds the RPMs and DEBs once
and publishes them to the staging channel at once, where the devel box (omx) and the staging box (omx2) install them.
Staging keeps testing, devel starts the next cycle at once, and promotion to the channel root later copies the same
files. The devel build is the real package at its real version, never a pre-release.

- **The trigger.** The caller's release workflow runs on `push: {branches: [devel]}` beside its tags. trigger-gate
  lets a push limited to tags, to `devel`, or to both through, and refuses any other branch filter.
- **What the build does.** build-rpm.yml and build-deb.yml treat a push to `refs/heads/devel` as a staged run. It
  builds against the staging channel and publishes to it, never to the channel root. It builds the full matrix, because
  promotion copies this one build to every cell. The full matrix there is every cell of `release-matrix/full.txt`,
  whatever releases and architectures the caller declares (`every-cell`, owner 2026-11-28: a wave line that moves
  devel -> staging is built in fc45 x86_64 and aarch64, trixie amd64 and arm64 by its one release build, so staging and
  production receive all four from it; plugin-qualify's own matrix built two of four on its devel wave 2026-11-27-n3
  line, run 46136711541). A pull request, a tag and a dispatch keep the caller's matrix (`tests/devel-every-cell.sh`).
- **The devel matrix switch (owner ruling 2026-11-26).** While the organisation variable `OMX_DEVEL_MATRIX` is
  `rpm-x86_64`, a merge to devel builds, stages and install-checks the quick rpm cell alone (fc45 x86_64,
  `release-matrix/quick.txt`), recorded as the quick set, and build-deb.yml runs no job: its preflight's `if:` is false,
  so every deb job reads skipped and its `skipped` output is `'true'`. Unset, or any other value, a merge to devel
  builds the full rpm and deb matrix as above. Only a push to `refs/heads/devel` reads it: a tag, a staged dispatch and
  a pull request never do. One switch for every repository, no caller changes; revert by deleting the variable
  (`tests/release-matrix.sh`, `tests/deb-disabled.sh`).
- **The version.** It builds the tree's own version with no tag and no snapshot suffix: `build-rpm.sh -r` and
  `build-deb.sh -r` give `<name>-<version>-<release>.fcNN` and `<name>_<version>`, the NEVRA a release of that version
  has. A dispatched staged run keeps its `+git` snapshot.
- **A version is built once.** The preflight reads the version with the packaging tool (`tree-version`: `rpmspec -q
  --srpm --qf '%{VERSION}'` of the spec, macros expanded, or `dpkg-parsechangelog -S Version` without the Debian
  revision). When the channel root or staging (of that kind) holds it already, `release-preflight` reads the commit that
  built it, `staging/<kind>/built/<name>/<version>.commit`, and the paths changed from it to HEAD:
  - none that can change a package (`package-paths.sh`: only `.github/**`, plus `bump-exempt`): the merge publishes
    NOTHING and stays green, a `::notice::` names the served version and files, the output `skip` is `true`, and the
    build, publish and verify jobs skip on it;
  - any other path: RED, each path named with the served version. A change that reached devel without its bump (a
    pull request that raced another, a direct push) is never lost behind a green skip;
  - no record (a version published before this model): the push itself is judged, `github.event.before..HEAD`:
    exempt paths alone are green with a notice that names the missing record, any packaged path is red by name until
    the version is bumped, and an all-zero or unreachable `before` is red by name. No record is seeded and no bump
    wave is needed. (`package-paths/served-change.sh`, the one judge of the preflight and of `devel-bump-check`.)
  No published version is rebuilt, and no epoch is used.
- **The source of an installed version is its build record, never a tag.** A devel publish carries no tag (tags exist
  only on main) and no commit in its name, so a job that reads a sibling's source at the version it installed asks the
  `installed-source` action: the build record of the tree the package came from (`<tree>/built/<name>/<version>.commit`,
  dnf's `from_repo`), a snapshot's `.git<time>.<short>`, then the tag `v<version>`; none of the three is red by name
  (`tests/installed-source.sh`). A `git fetch refs/tags/v<version>` of a devel-wave package dies with exit 128.
- **The caller is told.** `build-rpm.yml` and `build-deb.yml` declare the `workflow_call` outputs `skipped` (`'true'`
  when the merge built and published nothing) and `devel-version`, from the preflight job. A caller's own job that
  reads the run's artifacts (an install check, a test of the built packages) skips on it:

  ```yaml
  install-check:
    needs: rpm
    if: needs.rpm.outputs.skipped != 'true'
  ```

  in general `if: needs.<call>.outputs.skipped != 'true'`; otherwise it goes red on a merge that rightly published
  nothing. The output is a string: quote `'true'`. trigger-gate (`check.sh`, which the callers run over their
  workflows) refuses any other comparison (`!= true`, `== true`, `"true"`, which is no string in GitHub's expression
  grammar) and a bare test in an `if:`, naming file, job and expression (.github#299). The read is found in any case and
  by index too (`needs['rpm']['outputs']['skipped']`). Only the single quoted comparison, `!= 'true'` or `== 'true'`, is
  taken; everything else (`== 'false'`, `fromJSON(...)`, `'TRUE'`) is refused by design, even where it would work.
- **The pull request REPORTS a missing raise; it never refuses one.** A merge never raises the version: the one raise
  is at publish, by one script (owner 2026-12-05). `devel-bump-check` judges a pull request into devel as the merge is
  judged: when its head version is published, in the channel root or staging, every path changed since the recorded
  build that can change a package is reported as `::warning::`, named with the served file, and the step passes; with no record, the pull request's own
  change (`merge-base(base, head)..head`) is judged the same way, exempt paths alone passing with a notice. Which paths change a package has one definition, `package-paths.sh` (the `package-paths` action):
  everything but `.github/**`. README.md and `docs/` are NOT exempt: packages ship them (`%doc README.md` in
  omx-contract and omx-dsp). A repository adds globs through `bump-exempt` only for paths it shows its packages do not
  install, and a glob that covers one is refused by every reader of the list (`package-paths.sh --check`: the
  preflight, the pull request's check and the promotion), naming the glob and the file: anything under `packaging/`
  or `debian/`, a `%doc` or `%license` file of the spec's `%files` sections, a `debian/*.docs` entry, the source of a
  `debian/*.install` entry, or every path (`**`, `*`). A pull request cannot widen its own exemption over packaged
  files, nor change the value it is judged by: `devel-bump-check` reads `bump-exempt` from the caller's workflow file
  (`github.workflow_ref`) at the merge base, and when the head's value differs it judges with the base value, naming
  both (`exempt-at.py`, .github#292). A pull request that only widens `bump-exempt` and changes `.github/**` passes;
  the wider value applies once it is on devel. A push to devel is judged the same way by the value its caller had where
  its diff starts (the recorded build, else `github.event.before`), and a promotion by the value its caller (the `promote.yml` that calls `promote-staged.yml`)
  had at the recorded build (`base-exempt.sh`, one reader for all three, .github#294): a push or a tagged commit that
  widens the list over packaged changes is refused, naming both values. The channel is public: the check reads its tree and the record with the run's own `github.token`, never
  `PAGES_TOKEN`.
- **A snapshot of a published version is retired.** A dispatched staged run (`staged: true`, not a merge to devel)
  still builds a `+git` snapshot of the tree's version, but the preflight reads that version (`staged-version`) and
  refuses it when the channel root or staging holds a REAL build of it (`already-served.sh` with `STAGING=true
  REAL_ONLY=true`: a name carrying `.git`, `+git` or `~git` is a snapshot and does not count), naming the file. Bump
  the version on devel instead.
- **The install check** takes the staged package of exactly that version.
- **Published the moment it is built, into devel/rolling (owner 2026-12-08).** A merge to devel publishes its signed
  build into the ONE devel channel, `devel/rolling/<kind>`, in the same run: no seed, no wave fold carries it there.
  The preflight judges the version against `devel/rolling` ALONE (`already-served.sh ONLY_TREE=true`): a version
  staging or the root serves but `devel/rolling` lacks is built and published (its build number the next of every
  level, `build-number.sh`, so one number names one set of bytes everywhere). The publish passes `republish-served`
  to `publish-rpms` and `publish-debs` (`REPUBLISH_SERVED=true` for `publish-tree.sh`): the SAME build already served
  (rpm: the same `SHA256HEADER`, which signing does not touch; deb: the same bytes) is kept byte for byte, and ANOTHER
  build under a served name REPLACES it, said `republished`, signed, its metadata made again so the `repomd.xml` /
  `InRelease` checksum moves and a client refetches. Never refused there: devel is the internal channel, and the gate
  is production (nothing reaches staging or the root until it works). PRE: `republish-served` aimed at any tree but
  `devel/rolling/<kind>` is refused before anything is placed, naming `devel/rolling`. POST: the metadata of every
  directory (rpm primary) or suite (deb `Packages`) holding a file of the run lists it; the install check then installs
  it from `devel/rolling` in a clean container. `promote-wave` with `to: devel/rolling` is a DRIFT REPORT, never a
  copy and never a gate: it lists each path a wave holds that `devel/rolling` lacks or holds with other bytes (also in
  the job summary), writes nothing and exits 0 (`tests/publish-on-build.sh`).
- **One publish per repository and kind at a time.** The publish job of a merge to devel runs in the concurrency group
  `devel-publish-<owner>/<repo>-rpm` (or `-deb`) with `cancel-in-progress: false`, not in the channel's `live` group:
  another repository's release never waits behind it, and `channel-push` repeats a push that lost a race on the new
  tip. GitHub keeps at most one run RUNNING and one PENDING per group: when a third merge to the same repository
  arrives while one publishes and one waits, the waiting one is cancelled and the newest takes its place. The
  cancelled merge's version is then not staged; it was superseded by a newer version (each merge that changes a
  package carries its own bump), and if that version must be staged anyway, rerun the cancelled run's failed jobs.
- **Promotion copies it, from the commit that built it.** The real package's name holds no commit, so the staging
  publish of the merge to devel records the full commit beside it: `staging/<kind>/built/<package-name>/<version>.commit`
  (`built-commit` and `built-name` of `publish-rpms` and `publish-debs`, `record-built.sh`; a record naming another
  commit is refused). The name is ONE key for both kinds, the caller's `package-name`, which every reader uses too: never
  the spec's Name or the deb Source (plugin-db-qualification builds `plugin-qualification-records` RPMs from the deb
  source `plugin-db-qualification`). The kind stays in the path because each kind publishes in a run of its own. `promote-staged`'s find job reads it for every kind it promotes (one record missing, or two naming
  different commits, is refused) and promotes the real build only when the promotion's commit (the tag's, or the dry
  run's input) carries the same version in its spec and changelog (`tree-version`), is that commit or descends from
  it (`git merge-base --is-ancestor`), AND changes no package since it: every path from the build to it that can change
  a package (`package-paths`, the same definition and `bump-exempt` as the build) is refused by name, because a
  descendant with package changes is not the build being promoted. It then asks `collect.py` for `--commit real`, which no commit sha selects, and
  the install checks require that real version (no `.git`, no `+git`). Promotion copies its bytes, checked checksum
  for checksum.
- **When one kind published and the other failed.** build-rpm.yml and build-deb.yml are two workflows of the
  caller, each with its own preflight, and each preflight reads only its own half of the channel (`kind`): the RPMs a
  merge published never make its failed DEB half a skip, nor the other way round. So:
  1. **A failure outside the code** (a runner, the network, a lost push race past its retries): rerun the failed jobs
     of the failed workflow, `gh run rerun <run id> --failed` (or "Re-run failed jobs"). The rerun builds and
     publishes the same commit, its preflight finds its own kind unpublished in `devel/rolling`, `republish-served`
     keeps what the first attempt placed, and `record-built.sh` records the same commit for it.
  2. **A failure in the code** (the DEB does not build, its install check fails): fix forward. The pull request
     into devel carries the fix AND a version bump (`devel-bump-check` refuses it otherwise), and its merge builds
     and stages the new version, both kinds, from one commit.
  3. **The half-published old version is never promoted.** `promote-staged` refuses it: the kind that failed holds
     no build of it and no `built/` record, and a later merge that publishes that kind from another commit leaves two
     records naming different commits, which the find job refuses too. It stays in staging until the purge.
- **Tests.**
  - `tests/devel-push-staging.sh`: the workflow conditions for each kind of run, the version read, the refusal of a
    served file, the skip and the pull request's bump check, the promotion's checksums, its tie to the devel commit and
    its install checks, and trigger-gate.
  - `tests/build-devel-real.sh`: the real NEVRA (Fedora container).
  - `tests/devel-pr-staged-install.sh`: the next layer takes the staged build.

### Where it is

The staging channel is a second dnf tree and a second apt tree in the same channel repository
(`Open-Mixer/open-mixer.github.io`), beside `rpm/` and `deb/`, served by the same host and signed with the same key:

| | RPM | DEB |
| --- | --- | --- |
| tree | `staging/rpm/fedora/<release>/<arch>/` | `staging/deb/debian/<suite>/<arch>/` |
| URL | `https://www.openmixer.org/staging/rpm/fedora/$releasever/$basearch/` and `.../noarch/` | `https://www.openmixer.org/staging/deb/debian/<suite>/` |
| key | the real channel's: `/etc/pki/rpm-gpg/RPM-GPG-KEY-openmixer` | the real channel's: `/usr/share/keyrings/openmixer-archive-keyring.asc` |
| priority | `priority=10` (the real repositories keep dnf's default, 99) | `Pin-Priority: 600` on `Label: OpenMixer-Staging` (the real channel stays at 500) |

Every Fedora release and Debian release of the workflow's matrix has an index in the staging tree, empty or not, so a
machine that adds the staging channel never reads a 404. The release preflight, the channel prune and
channel-installability read `rpm/` and `deb/` only; the site deploy of openmixer-www replaces only the paths it owns.
On a machine that already holds a cached staging index, `apt-get update` only warns when a new index fails its signature
and keeps the old one; a fresh CI container has no cached index and fails correctly, so nothing is changed for it.

### The files a machine adds

The real channel first (openmixer-release, which installs the key), then these. They are `packaging/staging/` of this
repository, and `add-staging.sh` of the add-openmixer action writes them.

`/etc/yum.repos.d/openmixer-staging.repo`:

```ini
[openmixer-staging]
name=OpenMixer staging
baseurl=https://www.openmixer.org/staging/rpm/fedora/$releasever/$basearch/
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-openmixer
priority=10

[openmixer-staging-noarch]
name=OpenMixer staging (noarch)
baseurl=https://www.openmixer.org/staging/rpm/fedora/$releasever/noarch/
enabled=1
gpgcheck=1
repo_gpgcheck=1
gpgkey=file:///etc/pki/rpm-gpg/RPM-GPG-KEY-openmixer
priority=10
```

`/etc/apt/sources.list.d/openmixer-staging.sources`, with the system's Debian release for `<suite>`:

```
Types: deb
URIs: https://www.openmixer.org/staging/deb/debian/<suite>/
Suites: ./
Signed-By: /usr/share/keyrings/openmixer-archive-keyring.asc
```

`/etc/apt/preferences.d/openmixer-staging.pref`:

```
Package: *
Pin: release l=OpenMixer-Staging
Pin-Priority: 600
```

Where a package of the staging channel meets a dependency, it is taken over the real channel's, even over a higher
version; everything else comes from the real channel. The repository ids start with `openmixer` on purpose: channel-installability
disables every system repository whose id does, so the gate keeps judging the real channel alone on a machine that
has staging added (`tests/staging-installability.sh`). To take the staging channel off a machine, remove the three
files and refresh (`dnf makecache`, `apt-get update`).

### How a layer uses it

- **Publish to staging.** Dispatch the repository's release workflow on a branch with `staged: true` (never a tag).
  `build-rpm.yml` and `build-deb.yml` build the full matrix (fc45 on x86_64 and aarch64, trixie on amd64 and arm64;
  the quick set only when told quick, the ruling of 2026-11-26 above), against the staging channel,
  sign the packages with `OPENMIXER_PACKAGES_SIGNING_KEY`, assemble `staging/rpm` and `staging/deb` with the tree scripts
  of a real publish and push through `channel-push`, then install the build of that commit from the staging channel in
  a clean container. The real channel is not written. `staged` refuses a tag, `source-ref`, `publish` and
  `source-repository`.
- **Build against staging.** `staged: true` already does. A dry run on a branch takes `staging: true`: the build
  containers add the staging channel, and nothing is published. `staging` refuses a tag, `source-ref` and `publish`, so
  a release never builds against staged packages.
- **Anywhere else** (a consumer's own CI, the verify Job, an install test): `add-openmixer` with `staging: 'true'`, or
  the three files above on a machine that has openmixer-release. A consumer turns it on with one switch and has no
  per-package code: dnf and apt resolve to the staged builds.

For this wave only, the reusable workflows still accept `staged-deps` and ignore it, and `install-staged` is a no-op that says it is retired; both are removed in the wave's release pass once omx-panel, plugin-hostd and omx-clap-core have switched to `staging`.

The staged versions sort above the release of the same version (`<version>-<release>.git<commit time>.<sha>` for RPM,
`<version>+git<commit time>.<sha>` for DEB), so a consumer's floor on the coming version is met. The commit time, in
seconds, comes before the sha because a short sha sorts by chance: with it the staged build of a later commit sorts
above the build of an earlier one. A staging publish also drops the other staged builds of the same package and
version from the directories it publishes into, so the staging channel offers one build of a version, the last one
staged.

### Promoting a staged version

`promote-staged.yml` makes a staged build the release without building it again, so what the layers above were built
and verified against is what ships. A repository calls it from a `promote.yml` of its own (triggered by the push of the tag `v<version>`, with
`contents: write`; the header of `promote-staged.yml` has the caller). The version is the tag's and the commit is the
one the tag is on; a dispatch of the caller is a dry run that takes `version` and `commit` as inputs.

1. **Find.** The staging tree must hold the build of that one commit for every Fedora release, Debian suite and
   architecture of the matrix, with its source package, and must cover every release the channel root serves the
   package for. The commit must be on the default branch.
   A staged build of the quick set does not hold every cell, so it is refused here by name. Since a staged run
   holds the quick set alone (the ruling above), a version whose matrix is wider is released from its tag.
2. **Check.** Every RPM carries a good signature by a key the channel serves; every DEB is listed with its SHA256 in
   the signed staging index of its suite. Nothing is signed by a promotion.
3. **Publish.** The files go to `rpm/` and `deb/` through `publish-rpms` and `publish-debs`, in the publish group of
   the channel; the metadata is regenerated and signed, the packages are placed as they are, and the tree is compared
   with the staged checksums before the push is trusted.
4. **Prove.** Every promoted file is fetched from the served channel and its SHA256 compared with the staged one
   (`same bytes <sha256> <path>` lines in the run log), then the version installs from the channel root alone in a
   clean container of every release and architecture.
5. **Release.** Only then: the GitHub release of the tag that started the run, with the promoted files. The workflow
   never creates the tag.

Any refusal in 1 or 2 leaves the channel as it was. A run that is not a tag push stops after assembling an unsigned tree: nothing
is pushed or released. A promoted package keeps the version string of its staged build
(`<version>-<release>.git<commit time>.<sha>`, `<version>+git<commit time>.<sha>`), because its bytes are the same. The staged copies stay under
`staging/` until the purge. `tests/promote-staged.sh` and `tests/promote-publish.sh` hold the proofs.

### A build-dependency cycle: the bootstrap input

Two libraries of a wave can need each other's packages to build (plugin-hostd-protocol needs omx-clap-contract, while
omx-clap-core, which builds that package, needs plugin-hostd-protocol; Open-Mixer/.github#230). No order satisfies both. A
stage-box chain line breaks such a cycle with `bootstrap=`. `build-rpm.yml` and `build-deb.yml` break it with the
`bootstrap` input, the same mechanism: entries `<owner>/<repo>@<full commit>:<package>`. Each entry is one `-contract`
data package of the later library, built alone from its source at that commit (`actions/contract-bootstrap`:
`make install-contract`, packed as the library's packaging declares it). On Debian that is the library's own snapshot
build of the package, file for file: only the files its `debian/<package>.install` names, the directories its `.dirs`
names, and the changelog as `build-deb.sh` renders it (`render-changelog.sh`), so the library's build of the same commit
and the bootstrap never differ in a path or a byte (#240). The build job builds it before the
library's own build and installs it in the container, so it meets the build's dependencies. It is never released;
the library's own release replaces it. The entry must name the commit itself: a short sha, a ref, or an annotated
tag's object (whose checkout is another commit) is refused before anything is built.

When the consumer has to be **released** before the library, the build container is not enough: the channel must
serve the package. `bootstrap-only` makes the one bootstrap package the release of the run, with every gate of a
release (the preflight and its already-served check, channel-installability, the signed publish, the install check),
and checks out nothing of the calling repository. Its version is the house snapshot form, below the library's own
release of the same version and above a consumer's floor: rpm `<version>-0.git<commit time>.<short sha>%{?dist}`, deb
`<version>~git<commit time>.<short sha>`. The library's release of `<version>` supersedes it, and the channel's
`cells.tsv` records it under `<version>` (`served.sh <package> <version>` answers for it).

`contract-bootstrap.yml` is the caller, here and not in either library. A release publishes only on a tag push of its
caller; the library's `v<version>` tag is its full release; and the consumer's release workflow is the one its own
head carries. The caller reads one line of `.github/contract-bootstraps.txt` (`<package> <version>
<owner>/<repo>@<full commit>`):

- a push of the tag `bootstrap-<package>-<version>` on a commit of main releases that line;
- `gh workflow run contract-bootstrap.yml -f package=<package>` is a dry run of the same line and publishes nothing.

A line goes when the library's own release of its version is served. `tests/contract-bootstrap.sh static|rpm|deb`
holds the wiring, the line reader, the package, both version bounds and the commit refusals, each with its sabotage;
its deb arm also builds the fixture library with `build-deb.sh` and holds the two packages equal in every path and byte.

### The purge

After the wave's release pass has published every layer to the real channel, run `purge-staging.yml` (dispatched by hand, it being on the default
branch, the only place GitHub dispatches from; or as
the last job of the pass with `uses: Open-Mixer/.github/.github/workflows/purge-staging.yml@openmixer-v1` and
`secrets: inherit`). One job per kind empties `staging/rpm` and `staging/deb`, regenerates their empty metadata with
the tree scripts, signs it with the same keys and pushes through `channel-push`. A machine that still has the staging
channel added then reads an empty index.

The staging channel needs no hand step to come to exist: the first staged publish creates `staging/rpm` or
`staging/deb` with the signed index of every release of its matrix and the key, and a purge of a channel that never had
staging makes the same empty tree. Before that first publish the staging URLs answer 404, and a build that adds staging
then fails, naming the URL that answered 404: a staged build never falls back to the released dependency.

The one exception is the first layer of a wave (omx-contract's own staged run), whose build job adds staging before
anything was ever published to it. Its release workflow, and only it, passes `staging-bootstrap: true` to `build-rpm.yml`
and `build-deb.yml` (the input of the same name on `add-openmixer`), so that `add-openmixer` (add-staging.sh) adds
nothing and gives a notice when this machine's staging index and the staging key file both answer 404. The coordinator
of the wave sets it in that one caller. Even with the switch, a staging tree that exists without this release's index,
any other status, or an index whose signature does not verify still fails the step (`tests/staging-bootstrap.sh`).
After a purge the empty index is served, so the channel is added and loaded as usual. Each job refuses a checkout changed outside `staging/<kind>`, so `rpm/`, `deb/`
and the site are never committed (`tests/staging-publish.sh` checks them byte for byte). `dry-run: true` purges a
pulled copy and pushes nothing.

## Retiring a Debian release

A Debian release that is in neither `release-matrix/full.txt` (built) nor `release-matrix/frozen.txt` (served, never
built) is retired, and the retire-debian-suites workflow takes it out of every apt tree of the channel: `deb/`,
`staging/deb` and each `devel/<wave>/deb`. `tools/retire-debian-suites.sh` removes the release's whole suite directory
(its packages, `Packages`, `Release`, `InRelease`, `Release.gpg`) and the changelogs only it served, writes `cells.tsv`
again, and leaves every other release's index and signature byte for byte (a flat repository per release: no other
index names a path in it), after checking each of those `InRelease` files verifies against the tree's `openmixer.asc`.
The checkout is audited so nothing else changed, and the push is channel-push's, one signed commit per tree. A
`workflow_dispatch` is the dry run: it lists every path it would remove, per tree, and pushes nothing; a tag
`retire-debian-suites-<n>` on this repository is the removal (`tests/retire-debian-suites.sh` proves the script on a
stub channel). A promotion refuses a channel that still serves a
retired release (promote-staged/collect.py), so run the retirement right after a release leaves the matrix.

    gh workflow run retire-debian-suites.yml -R Open-Mixer/.github                 # dry run: the plan
    git tag -s retire-debian-suites-1 origin/main && git push origin retire-debian-suites-1

## The quick set and the full matrix

A release builds four cells: Fedora 45 on x86_64 and aarch64, Debian trixie on amd64 and arm64. Debian is trixie
only (owner ruling 2026-11-28): no release is built for bookworm, and what was published for it is removed from every
channel, the real one, staging and each devel/<wave> tree, by the retire-debian-suites workflow (above). Fedora 44 is no longer built, judged or installed in CI (owner ruling 2026-11-19: every machine is on Fedora 45); the fc44 trees stay served as they are, and nothing there is pruned without a separate decision. `.github/actions/release-matrix/frozen.txt` lists each such release (`rpm 44`): a promotion does not hold it against its matrix, so the frozen tree is left as it is and the promotion covers the built releases. The noarch view check of a publish (publish-rpms/noarch-views.py) does not judge a frozen release either: nothing builds there, so no run could mend a difference left in it.
Every run builds the full matrix (`full.txt`) unless it asks for less. A run that needs only enough of a version for
the next layer to go on can ask for the **quick set** (`matrix: quick`, or `OMX_RELEASE_MATRIX=quick`):

| kind | cells |
|------|-------|
| rpm  | fc45 x86_64 |
| deb  | trixie arm64 |

The quick set leaves aarch64 RPMs and amd64 DEBs out, so a consumer on those cells cannot install a version built
with it: the amd64 CI runners (zynthian-ui, omx-plugins' Debian packages, plugin-hostd's own-host page) install from
the deb channel, and while the quick set was the default every one of their runs failed on a version the wave had not
built there. That is why the full matrix is the default (owner ruling 2026-11-26).

The set is written once, in `.github/actions/release-matrix/quick.txt`. `build-rpm.yml` and `build-deb.yml` ask the
`release-matrix` action in their first job, and the build jobs and the install checks both run for the cells it
names, no others. The run says which set it builds, and why, in a notice.

### Which set a run builds

| run | `matrix` input | `OMX_RELEASE_MATRIX` unset | `quick` | `full` |
|-----|----------------|----------------------------|---------|--------|
| any | `quick` or `full` | the input | the input | the input |
| a tag, or `source-ref` | empty | **full** | quick | full |
| `staged: true` | empty | **full** | quick | full |
| `workflow_dispatch`, not a tag | empty | **full** | quick | full |
| a pull request, a push to a branch | empty | full | full | full |

- **A caller that changes nothing** passes no `matrix`. Its tag push builds the full matrix, as it always did,
  unless the organisation variable `OMX_RELEASE_MATRIX` is `quick`. The default is full on purpose: a tag pushed by
  hand with no wave open must never publish four cells of eight because nobody said otherwise.
- **`OMX_RELEASE_MATRIX`** is the one thing the release chain sets: `quick` when it opens a wave, `full` (or
  removed) before the final release of each repository. It is an organisation variable because a tag push carries no
  inputs, and the callers' workflow files stay as they are.
- **A caller can decide for itself** by passing `matrix`; `release-c-lib.yml` hands its own `matrix` input on.
- **A staged run is the full matrix unless told quick** (owner ruling 2026-11-26, superseding the quick staging of
  2026-11-23): only `OMX_RELEASE_MATRIX=quick` or `matrix: quick` narrows it, and then a caller whose releases hold no
  quick cell of a kind is refused rather than given its full matrix.
- The quick set wins: a caller's architectures only narrow it within the set, and when they leave no cell (an
  amd64-only caller while the set is trixie arm64) the run builds the set's own cell, never the caller's full matrix. Only
  a caller whose releases hold no quick cell of a kind builds its full matrix of that kind and says so (a staged run
  is refused instead).

### Checks follow the set

A check outside the release workflows (a full-stack install check after the publish, like plugin-hostd's
`plugin-hostd-full`, or a repository's ordinary CI matrix of containers) covers the cells the set builds and no others
(ruling D25): while `OMX_RELEASE_MATRIX` is `quick` only the quick cells, and `full` (or the variable unset) adds the
rest. A cell the channel does not serve for the wave is skipped by reading the variable, never deleted from
the workflow, and comes back with `full`. Without this a check can only fail on a cell the set never built, every quick
release ends red, and a real failure no longer stands out (Open-Mixer/.github#59).

The `check-matrix` action renders such a matrix. The caller writes its whole matrix once; the action reads
`quick.txt` through `release-matrix`'s `matrix.sh`, so the quick set is still written in one place:

```yaml
  checks:
    runs-on: ubuntu-latest
    outputs:
      deb: ${{ steps.m.outputs.deb }}
      deb-count: ${{ steps.m.outputs.deb-count }}
    steps:
      - id: m
        uses: Open-Mixer/.github/.github/actions/check-matrix@openmixer-v1
        with:
          wave: ${{ vars.OMX_RELEASE_MATRIX }}
          deb-releases: '["trixie"]'
          deb-arches: '["amd64", "arm64"]'

  full-deb:
    needs: [deb, checks]
    if: needs.checks.outputs.deb-count != '0'
    runs-on: ${{ matrix.cell.runner }}
    container:
      image: ${{ matrix.cell.image }}
    strategy:
      matrix:
        cell: ${{ fromJSON(needs.checks.outputs.deb) }}
        mode: [default, headless]
```

Each cell carries its container image and the runner of its own architecture (`{"suite": "trixie", "arch": "arm64",
"image": "debian:trixie", "runner": "ubuntu-24.04-arm"}`). The inputs name the split: `arm-arches` (default `aarch64
arm64`) and `arm-runner` (default `ubuntu-24.04-arm`) for a cell that needs the ARM runner, `x86-runner` (default
`ubuntu-latest`) for every other cell; no architecture is written in the script. A caller with its own pool passes the
expression its x86 jobs already use (`x86-runner: ${{ vars.OMX_RUNNER || 'ubuntu-latest' }}`), so `runs-on: ${{
matrix.cell.runner }}` keeps the runner those jobs had. The development set's debs are trixie arm64 only, and an amd64
container resolves an arm64 `-dev` package that dpkg then refuses (omx-panel ci 44563540081). `build-deb.yml` already
sends its arm64 build and install-check cells to `ubuntu-24.04-arm`, and `build-rpm.yml` and `clap-headers-deb.yml` do
not read check-matrix, so their runner expressions are untouched. `images` is
the list of images alone, for a CI job that runs on the runner's own architecture. Unlike a release, a kind whose
matrix holds no quick cell renders no cell while `quick` (count 0, the job is skipped), never its full matrix. The
notice names the cells skipped. The cell is a matrix dimension of its own (`matrix.cell`), not an `include`: `include`
rows beside another dimension (`mode`) overwrite each other's added keys. `tests/check-matrix.sh` renders quick and
full for plugin-hostd's checks and for a CI image list, with two sabotages.

The install checks of `build-rpm.yml` and `build-deb.yml` already take their cells from the release's own first job.

#### Every workflow takes its cells from the one list

No workflow of this repository writes a cell list of its own; `tests/no-hardcoded-cells.sh` fails when one does. Each
declares its whole matrix once, as the `releases` and `arches` it hands to a plan job, and every job below takes its
cells from that job's output. A build and a publish use `release-matrix` (its `cells` feed `strategy.matrix.include`);
a check uses `check-matrix` (its `images`, or `cells`). Both name what they skipped while the wave is quick.

| Workflow | Primitive | Quick | Full |
| --- | --- | --- | --- |
| `pugl-nanovg-deb.yml`, `mod-host-protocol-deb.yml`, `surge-xt-deb.yml` | `release-matrix` (a build and a publish) | trixie arm64 | trixie, amd64 and arm64 |
| `pugl-nanovg-rpm.yml`, `surge-xt-rpm.yml` | `release-matrix` | fc45 x86_64 | fc45, x86_64 and aarch64 |
| `mod-host-protocol-rpm.yml`, `clap-rpm.yml` | `release-matrix` | fc45 x86_64 | fc45, x86_64 and aarch64 |
| `clap-headers-deb.yml` | `release-matrix`, arch `amd64` standing for an `Architecture: all` package | trixie | trixie |
| `release-package.yml` build, install check, layout | `release-matrix`, `Architecture: all` as above; the oldest release of the set builds it | trixie | trixie |
| `release-package.yml` install check from the channel | `check-matrix` (a check, after the publish) | fedora:45, debian:trixie | the same |
| `ci.yml` language packs | `check-matrix` (an ordinary CI image list) | fedora:45, debian:trixie | the same |

A build run by hand (`workflow_dispatch`) takes a `matrix` input (`quick`, `full`, or empty: the variable, and the full
matrix without it, owner ruling 2026-11-26); `clap-rpm.yml` is dispatch-only and no longer runs on a pull request, by the rule no heavy Action on a push or pull request, tags and dispatch only, plus one named lint (the check of a change to its spec, pins or file is a dry-run dispatch of it). The one-cell jobs of `ci.yml` (key transition,
staging, channel installability) are toolchain arms on an image the quick set always builds, and the test holds each to
the set. What stays literal, each with its reason, is the `ALLOW` list of the test: the whole matrices the reusable
workflows declare as input defaults, all handed to
`release-matrix`. `promote-staged.yml` is left whole on purpose: it promotes the whole matrix (its collect step refuses
a staged tree that lacks any cell), so its install checks cover what it promotes.

### What the channel records

The tree scripts write `cells.tsv` at the top of each tree (`rpm/cells.tsv`, `deb/cells.tsv`, and the same under
`staging/`), one line per package and version, tab separated:

```
# package	version	set	cells
omx-contract-devel	3.13.0	full	fc44/aarch64 fc44/x86_64 fc45/aarch64 fc45/x86_64
omx-contract-devel	3.14.0	quick	fc44/x86_64 fc45/x86_64
```

The cells are read from the files in the tree at every publish. The set is that of the run that published the
version; `-` marks a version published before sets were recorded. The file is page data, not signed, and nothing
installs from it: the channel page reads it to show which cells a version has.

### The final release

A version the channel has for the quick set alone is not a release: five cells cannot install it. Two things hold
the line.

- A release of the full matrix reads `cells.tsv` after its build has installed its dependencies, in every build job,
  and **refuses** when one of them is a version marked `quick`, naming it and its cells. The dependency is released
  for the full matrix first. A channel that serves no `cells.tsv` yet records no quick version and the check says so;
  a channel that cannot be read fails the run.
- A quick version becomes a full one by going out again for the full matrix: a new tag, or the same tag run again
  with `republish: true`, which keeps the files already published and adds the missing cells. Its line in `cells.tsv`
  then reads `full`.

The check sees what the build installed, so it covers build dependencies and whatever they pull in. A package that
is only a run-time dependency, never installed by the build, is not seen by it; the install check of the release is
what meets it.

`tests/release-matrix.sh` renders every row of the table above from the workflows as written, and runs `cells.sh`
and `quick-deps.sh` on trees of its own.

### Catching a served version up

A cell that joins the quick set (trixie amd64, 2026-11-13) has no build of the versions already tagged and served.
`republish` cannot fill it alone: it rebuilds every cell of the run, and its rebuilt arch-independent packages
(`all`, `noarch`) and source rpms carry other bytes under the names the channel serves. A **catch-up** fills only
what is missing.

A catch-up used to be started by hand: `gh workflow run release.yml ... -f source-ref=v<version> -f publish=true
-f catch-up=true`. **That recipe is retired** by "Publish only by tagging": a dispatch publishes nothing, and a re-run of
a tag run repeats the inputs of the tag push, which carry no `catch-up`. A catch-up can be a dry run by dispatch (the
plan and the assembled tree are the proof), and the publish of a missing cell waits for a design that is a tag push
(the open question is which tag; until then a new version tag fills the cell). The plan, the refusals and the
publish rules below are unchanged and still tested.

- **The plan.** The first job (`release-matrix`, `matrix.sh`) takes the set's cells as above, reads `<kind>/cells.tsv`
  from the channel repository (the API, not the Pages site, which lags a push), and leaves out every cell the tag's
  version already records for the release's packages (`binary-names`, or `package-name`). A package whose line records
  only `all` or `noarch` cells in a release serves that whole release and is not judged there. Nothing missing is
  green: the run says so and builds and publishes nothing. **Refused by name:** a version the channel does not serve
  (that is a release), a package of the release with no line at that version, a cell some packages serve and others
  lack, a staged run, and `republish` beside it.
- **The preflight** does not run the already-served check for a catch-up: the version is served by definition.
- **The publish** pulls the channel with its metadata. Before anything is placed, every file whose path the tree
  already holds is judged: an `all` deb, a `noarch` rpm or a source rpm is **dropped** from the publish, by path, and the
  log says `dropped ...`; any other file is **refused**, named, byte-identical or not, and nothing is placed or signed.
  Only the Debian releases (deb) or directories (rpm) that received a package get their index made and signed again;
  every other file of the channel keeps its bytes, the key file and repository file too unless a new key must be
  served. `cells.tsv` gains the new cell and keeps the version's set. The install check runs for the new cells only.

`tests/catch-up-plan.sh` (the plan, the refusals, the workflow wiring) and `tests/catch-up-publish.sh rpm|deb` (a
catch-up onto a fixture channel, served files byte-identical, an overwrite refused) run in CI, each with a sabotage
that goes red.

### An `all` package pinned by its source

A Debian suite of the channel is one flat index for every architecture: an `Architecture: all` deb is served to all of
them, and apt takes the newest version of each package as its candidate and never an older one to meet an exact
dependency. plugin-hostd 0.20.5 and 0.20.6 went out while the quick set's Debian cells were trixie arm64 alone; their
`plugin-hostd-contract` (all) became the candidate on amd64 too, where `plugin-hostd` 0.20.4 asks for
`plugin-hostd-contract (= 0.20.4)`, and `apt-get install plugin-hostd` failed there (Open-Mixer/.github#59).

So the deb publish (`publish-tree.sh`) **refuses**, before anything is placed or signed, an `all` package that becomes
its suite's newest while a package of the same source in the run pins it exactly (`= ${source:Version}`,
`= ${binary:Version}`) and the run does not build that package, at that version, for every architecture of the suite
that already serves it. The refusal names the `all` package, the suite, the pinning package and the architectures
left behind. The pinners are those of the run and also those the suite already serves: the newest served arch package of
the same source whose `Depends` holds the all package's current version exactly (read from the pulled tree's `.deb`
files) is left behind on every architecture the run builds no such package for, so an all package published alone is
refused too (Open-Mixer/.github#61, `tests/arch-all-served-pin.sh`). Build them too (the full matrix, or a quick set that covers them). A catch-up is never refused by it: it
drops the served `all` package, so the missing architecture of such a release is filled as above. The rpm
publish has the same refusal for a `noarch` package (Open-Mixer/.github#62; omx-clap-libs 0.32.4 on fc44, where
aarch64 serves 0.32.3 binaries that require `omx-clap-contract = 0.32.3-1.fc44` and the quick set built x86_64
alone): it is judged against the Fedora release (`fedora/<release>/noarch`), the pin is `Requires: name =
%{version}-%{release}` of a package of the same source rpm in the run, and the refusal names the `noarch` package, the
release, the pinning package and the architectures built and left behind, and ends `nothing was placed or signed`.
dnf itself still meets the exact pin with the older `noarch` build (measured on fedora:44, dnf5, aarch64 view of a
tree holding 0.32.3 and 0.32.4 of the contract: it installs omx-clap-libs 0.32.3 with contract 0.32.3), so the
refusal does not guard against an uninstallable binary: it keeps the channel's newest `noarch` build from being
one no served architecture's binary matches, which the release gate's newest-only check reads as red. `tests/arch-all-pin.sh`
(deb), `tests/arch-all-served-pin.sh` (deb, served pinners) and `tests/noarch-pin.sh` (rpm) reproduce the case on a fixture channel, with the passing arms (every
architecture built, an older package, the catch-up, a package nothing pins exactly) and a sabotage.

The guard judges only the architectures the release matrix publishes (Open-Mixer/.github#135). It reads them from
`release-matrix/matrix.sh`, the script the releases take their cells from: `MATRIX_SET` when the run has one, else the
organisation variable `OMX_RELEASE_MATRIX` (a regeneration such as the prune of the channel repository has no
`MATRIX_SET` and passes the variable through; without it the matrix is full and every architecture is judged). While the
matrix is quick no aarch64 rpm is published, so a quick release's noarch packages in the x86_64 trees are not refused
for aarch64; a skew inside a published architecture stays refused, an empty set is refused by name, and no kept package
is relabelled in `cells.tsv`. `tests/noarch-pin-matrix-arches.sh` proves each arm, with the architecture filter as its sabotage.

### A quick release writes the quick trees alone

While the set is `quick` the platforms are the quick cells and nothing else: every other tree keeps what it serves
until the full matrix publishes. A quick release never builds an aarch64 rpm, so its `noarch` package must not reach an
aarch64 machine: in `fedora/<release>/noarch`, which dnf reads on every architecture, it did (omx-dsp-contract 0.32.1
needs omx-dsp-devel 0.32.1, which no aarch64 tree served, and the aarch64 cells refused it). So, with `MATRIX_SET=quick`:

- `publish-rpms` places a `noarch` package that NEEDS an architecture in `fedora/<release>/<arch>` for each
  architecture `quick.txt` names for its release (`x86_64` for fc45); a release with no quick rpm cell is refused. A
  repository directory serves a `noarch` package like any other, and dnf takes the newest of the two directories. A
  `noarch` package needs an architecture when its `Requires`, followed through the packages of the run built from the
  same source rpm, reach an arch package (omx-dsp-contract -> omx-dsp-devel), or when an arch package of that source pins
  it exactly (`= %{version}-%{release}`) and some architecture tree of the release serves that package and the run did
  not build it there (omx-clap-libs -> omx-clap-contract, the #62 case).
- **Every other `noarch` package goes into `fedora/<release>/noarch`, served to every architecture** (Open-Mixer/.github#267).
  Placing every `noarch` package in the quick trees starved aarch64 of packages that need nothing of it: from omx-contract
  3.20.0 on, `omx-contract-devel` (which requires only `omx-contract-data`, noarch, same source) went into
  `fedora/45/x86_64` alone, the aarch64 view (`fedora/45/aarch64` + `fedora/45/noarch`) kept serving 3.19.1, and an
  aarch64 build needing `omx-contract-devel >= 3.21.0` found no match (run 45459465038, job 138685304544, against
  x86_64's job 138685304854 which installed 3.21.0).
- **A publish never leaves the newest build of a `noarch` package different across the architecture views.** After
  placing, `publish-tree.sh` reads every architecture view of the release (`fedora/<release>/<arch>` with
  `fedora/<release>/noarch`, for each architecture directory the release holds) and, for every `noarch` package name the
  run published, compares the newest build each view serves. A difference is refused, naming the package, the release and
  each view's newest version, unless the newest build needs an architecture as above, judged on the tree (its own
  architecture tree and `noarch`, the same source rpm), or the lower view's tree serves an arch package pinning the older
  build exactly. A refused run pushes nothing. `noarch-views.py report <tree>` lists the same differences for the whole
  channel. An
  `all` deb needs nothing new: a quick release builds only the quick set's suites, and each of them is a quick cell on
  every architecture it serves.
- `channel-installability` judges the quick cells alone (`--cell RELEASE/ARCH`, filled from `quick.txt` by `run.sh`
  when `MATRIX_SET` is `quick`) and names every other cell "outside the cells of the set, not judged". The publish
  actions set `MATRIX_SET`; the reusable `channel-installability.yml` passes `OMX_RELEASE_MATRIX`.

`tests/channel-installability.sh rpm_quick` replays the omx-dsp case on a fixture channel: the check of the quick release
is green and leaves aarch64 out, the contract lands in the `x86_64` trees alone, the `aarch64` and `noarch` trees hold
what they served, and a machine of each architecture still installs everything it is served.

### Tests

`tests/staging-channel.sh` (the workflows rendered, the precheck as written, the repository files, the purge guard),
`tests/staging-publish.sh rpm|deb` (a staged publish, a client and the purge on a stub channel, in a Fedora or Debian
container), `tests/staging-bootstrap.sh rpm|deb` (the first staged run into a channel with no staging path, served
over HTTP, and the next one after a purge) and `tests/staging-installability.sh` (the gate's verdict with and without a staged minor) run in CI.

## openmixer-release, the package that adds the repository

A machine adds the channel by installing `openmixer-release`, as RPM Fusion's machines do with
`rpmfusion-free-release`: a change of baseurl, key or Debian release reaches every machine as an update of that
package. The packaging is `packaging/openmixer-release`; workflow `release-package.yml` builds it and
publishes it.

| | RPM | DEB |
| --- | --- | --- |
| repository | `/etc/yum.repos.d/openmixer.repo`, ids `openmixer` and `openmixer-noarch`; `openmixer-testing` and `openmixer-testing-noarch` (the staging channel, disabled, as Fedora's updates-testing) | `/etc/apt/sources.list.d/openmixer.sources`, deb822, a link to the source of the system's `VERSION_CODENAME`; `/etc/apt/sources.list.d/openmixer-testing.sources` (the staging channel, trixie, `Enabled: no`, as the RPM's `openmixer-testing`) |
| key | `/etc/pki/rpm-gpg/RPM-GPG-KEY-openmixer`, the channel's `rpm/RPM-GPG-KEY-openmixer` | `/usr/share/keyrings/openmixer-archive-keyring.asc`, the channel's `deb/openmixer.asc` |
| stable name | `rpm/openmixer-release.noarch.rpm` (the oldest Fedora release's build; noarch installs on every release) | `deb/openmixer-release.deb` |
| updates from | `fedora/<release>/noarch/` of the tree: one build per Fedora release of the set, since the dist tag `.fcNN` ties a build to its release | `debian/<suite>/all/` of the tree |

The DEB ships one source per Debian release the channel serves (bookworm, trixie) and links the one of the
running system at configure time: the stable `.deb` is one file for every release, and the sources stay
package contents, so an upgrade changes them. A system whose codename the channel does not serve fails the
install. A system upgraded to another Debian release relinks with `dpkg-reconfigure openmixer-release`.

### The testing repositories

openmixer-release installs the staging channel of the release wave as a testing repository, present and disabled, as
`fedora-repos` installs updates-testing: what a wave has proved, before its release tag publishes it. Turning it on is
the tester's whole opt-in, and turning it off returns the machine to the real channel at the next upgrade (apt and dnf do
not downgrade what is installed).

| | RPM | DEB |
| --- | --- | --- |
| file | `openmixer-testing`, `openmixer-testing-noarch` in `/etc/yum.repos.d/openmixer.repo` (`%config(noreplace)`) | `/etc/apt/sources.list.d/openmixer-testing.sources`, a file postinst writes from `/usr/share/openmixer-release/testing/openmixer-testing-<suite>.sources` |
| tree | `staging/rpm/fedora/$releasever/`: fc45 x86_64 and noarch, the tested platform | `staging/deb/debian/trixie/`: arm64 and all, the tested platform (Zynthian, the Pi); an amd64 machine finds only the `all` packages there, and bookworm gets no testing source |
| on, once | `dnf --enablerepo=openmixer-testing --enablerepo=openmixer-testing-noarch upgrade` | none: apt has no per-command switch |
| on | `dnf config-manager setopt openmixer-testing.enabled=1 openmixer-testing-noarch.enabled=1` | `sed -i 's/^Enabled: no$/Enabled: yes/' /etc/apt/sources.list.d/openmixer-testing.sources && apt-get update` |
| off | the same with `enabled=0` | `sed -i 's/^Enabled: yes$/Enabled: no/' /etc/apt/sources.list.d/openmixer-testing.sources && apt-get update` |

An upgrade of openmixer-release keeps the choice: the RPM file is not replaced, and the DEB's postinst rewrites the
source from the package's copy (so a new URI or key arrives with the upgrade) and keeps its `Enabled` line, `yes` only
when it read exactly `Enabled: yes`. Removing the package removes the testing source with the real one.

No priority and no apt pin: enabled, the newer build wins, as with updates-testing. The staged versions sort above the
release of the same version (`+git<commit time>.<sha>`, `.git<commit time>.<sha>`), so a staged build is taken without
a pin, and the released build of a later version is taken over it as soon as the real channel serves it. A pin above
500 would hold a tester on a staged build after the real channel moved past it; a disabled deb822 source is not read at
all, so it cannot win whatever the pins say. The `Pin-Priority: 600` of `openmixer-staging.pref` is the CI's
(`add-staging.sh`, "The files a machine adds"), where a build must take the staged dependency even over a higher
released one. A machine has one or the other: the testing source and `openmixer-staging.sources` name the same tree, so
both enabled is the same source twice.

`install-check.sh` refuses a machine where a testing repository is missing or enabled; on Debian it also enables the
testing source once, requires its signed index to load with the shipped key and no warning, and requires apt to read
nothing from it once disabled again.

The key is the file the channel serves at build time, read over HTTPS from `www.openmixer.org`, never kept in
this repository: a key added to the channel (channel-keys.sh) reaches machines by the next release of the
package. The channel is not the trust root for that file: `.github/actions/import-gpg-key/pinned-fingerprints.txt`
lists the primary fingerprints OpenMixer signs with (the release key of 2026-11-01, the release key before it that signed every package published until then, the first channel key, and the site key that
signs the channel commits), and every reader of a served key file (the publish actions, `channel-keys.sh`, this
build) refuses a file holding any other primary. A new signing key is therefore a reviewed commit to that list
first, then served by a publish. Its public half is also committed in `.github/actions/import-gpg-key/served-keys/`:
every publish serves it next to the keys the channel already served (the old public keys stay served, so installed
systems keep verifying), and the build of openmixer-release ships the served file plus those committed keys.

To release: bump `Release:` in the spec and add the same version on top of `debian/changelog` (build.sh
refuses a build where the two differ), merge, and push the tag `openmixer-release-<Version>-<Release>`, for
example `openmixer-release-1-2`. Without that tag the workflow is a dry run: both packages are built, each is
installed in a clean container with a package of the channel installed through the repository it adds
(`install-check.sh`), and the unsigned trees with the stable names are attached to the run. A release signs,
publishes into the tree and at the stable names, checks from a clean container of every cell of the set (check-matrix)
that the stable name carries the release and installs, and last runs `served-check.sh`: every Fedora release of the
set serves the package in its own noarch tree (fc45 served the fc44 build at the stable name and never an update
until 1-5, 2026-11-15; the rpm job builds one RPM per release of the set since).

`add-openmixer` is the action the shared workflows use to add the channel to a build or install-check
container: it installs the stable name from `base-url`.

## A channel that is not OpenMixer's (FreeREAC)

`build-rpm.yml` and `build-deb.yml` publish into the channel named by `target-repo` and `base-url`. The key and the
repository file are inputs too, and default to OpenMixer's, so a caller that passes none changes nothing:

| input | default | FreeREAC passes |
| --- | --- | --- |
| `target-repo`, `base-url` | `Open-Mixer/open-mixer.github.io`, `https://www.openmixer.org` | `FreeREAC/freereac.github.io`, `https://freereac.github.io` |
| `key-file` | `RPM-GPG-KEY-openmixer` / `openmixer.asc` | `RPM-GPG-KEY-freereac` / `freereac.asc` |
| `committed-keys` | `true` | `false`: OpenMixer's committed keys are never served by another channel |
| `signing-fingerprint` | none | the channel's one key: a secret mapped to another key refuses the run before anything is signed |
| `repo-file` (rpm) | `packaging/openmixer-release/openmixer.repo` | `packaging/freereac-release/freereac.repo` |
| `label` (deb) | `OpenMixer` | `FreeREAC` |

The signing key and its passphrase reach the workflow under the declared secret names; the caller maps its own secrets onto
them (`OPENMIXER_PACKAGES_SIGNING_KEY: ${{ secrets.RPM_GPG_KEY }}`, `PACKAGES_SIGNING_PASSPHRASE: ${{ secrets.RPM_GPG_PASSPHRASE }}`).
A channel serves exactly one key and the two channels share none. `tests/channel-profile.sh` publishes through both profiles.

The two channels are independent (owner ruling 2026-11-23, .github#224): neither serves a package of the other,
openmixer-release requires nothing FreeREAC's channel serves (1-10), `add-openmixer` installs one channel's release
package per call, and the installability gate reads no channel but the one it judges. A job that needs both adds each;
a REAC rig adds FreeREAC's repository (`freereac-release`) for reac-pw.

The tree scripts refuse the crossing (`publish-rpms/channel-owner.sh`, `tests/channel-owner.sh`): a run of one house
organisation publishing into the other's channel, or a package whose URL (rpm) or Homepage (deb) names one
(`github.com/FreeREAC/`, `freereac.github.io`; `github.com/Open-Mixer/`, `openmixer.org`) going into the other's, is
refused before anything is placed. FreeREAC's packages had reached this channel two ways: FreeREAC release.yml files that
named no `target-repo` (libreac and reac-pw until 2026-11-18) took the default, `Open-Mixer/open-mixer.github.io`, and a
republish workflow of this repository (publish-freereac.yml, removed) built libreac 1.11.0 and reac-stageboxes 0.1.0 for
it; the freereac-release mirror (removed) was the third.

### Taking FreeREAC's packages out of the channel

The channel's prune cannot drop them: openmixer-release 1-9, still served, requires freereac-release.
`remove-freereac-packages.yml` does, and removes nothing else: `tools/remove-freereac-packages.sh` takes out the files whose
own header names a FreeREAC source (freereac-release, libreac, reac-pw, reac-stageboxes, a constant) and FreeREAC as home,
and only where FreeREAC's channel serves the same package at the same version or newer for the cell; every other one is
kept and printed as a gap. It makes the metadata again with the publish's tree scripts, signs it, and refuses any other
change (`tests/remove-freereac-packages.sh`). Once openmixer-release 1-10 is published, the tag runs it, from main (a
dispatch is a dry run):

```
git tag -s -m 'remove-freereac-packages-1' remove-freereac-packages-1 origin/main
git push origin remove-freereac-packages-1
```

A dry run on 2026-11-23 removed 33 rpm and 11 deb files and kept 22 for gaps: the fc44/fc45 source rpms (FreeREAC's
channel serves no SRPMS) and every bookworm deb (it serves no bookworm). Those stay until FreeREAC serves them or the owner
rules them dropped; a second tag then removes them. openmixer-release 1-9 is left uninstallable from this channel alone,
which dnf and apt never offer while 1-10 is the newest. The workflow, the script and the test are deleted once nothing is
left to remove.

### A recommended package that is released in the same set

`build-rpm/floors.sh` and `build-deb/floors-deb.py` write each floor from the version the repositories of the build
serve. When a package recommends another of ours that is released with it and has no build for the architecture yet, no
repository serves it. The version then comes from the release set: a file of `<package> <version>` lines, named by
`FLOORS_RELEASE_SET`, else `/var/local/openmixer.org-deps/RELEASE-SET`, where `devel-deps` puts the RELEASE-SET of the
tag's dependency set after checking it against SHA256SUMS. An installed or served package always wins over the list, and
a name in neither is refused. A FreeREAC name (`libreac*`, `reac-*`, `freereac-*`) is refused as a dependency too, not
only as a recommendation: its packages come from a second channel, and a build that did not add it
(`also-release-package: freereac-release` with `also-base-url`) would otherwise ship with no floor for them. The scripts
that pack a release write the list from the versions they release; nobody types one. `tests/build-rpm-floors.sh`,
`tests/build-deb-floors.sh` and `tests/devel-prerelease.sh` hold it.

### A sibling below its floor is named before anything compiles

A check job that installs one of our packages from the channel and builds against it calls `installed-floors` between
the install and the build, naming the packages. It reads each floor from the caller's `packaging/deps.txt` (a `-devel`
package with no row of its own takes the row of the package it is built from) and the installed version, and a package
below its floor ends the job with `needs <name> >= <floor>, found <version>` (`found none` when it is not installed),
never a compiler error about a symbol the older package lacks. `tests/installed-floors.sh` holds it.
