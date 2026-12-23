# Changelog

All notable changes to this project will be documented in this file.

The format is based on [Keep a Changelog](https://keepachangelog.com/en/1.0.0/),
and this project adheres to [Semantic Versioning](https://semver.org/spec/v2.0.0.html).

## [Unreleased]

## [1.0.17] - 2026-12-22

### Fixed

- Backed up PostgreSQL 16 servers again. The move to Amazon Linux 2023
  (1.0.4) installed the PostgreSQL 15 client, and `pg_dump` refuses to
  dump a newer server, so every `DB_VOLUME` backup of a PostgreSQL 16
  database failed with `aborting because of server version mismatch`.
  The image now installs `postgresql16`, chosen by the new
  `POSTGRESQL_MAJOR` build argument, and the build fails if the
  installed `pg_dump` reports a different major version.

### Security

- Pinned `aws-backup-base` 1.2.5 (was 1.2.4). Its own `supercronic` is
  built with Go 1.27.5. This image replaces that binary, but Docker Scout
  still scans the base layer's copy, and the 1.2.4 copy (Go 1.27.4)
  failed the Scout gate on CVE-2026-97044, CVE-2026-97047,
  CVE-2026-97048 and CVE-2026-97050.
- Added a reviewed exception for CVE-2026-144963
  (GHSA-c3cf-rq9c-2hg9) in `docutils` 0.16 to `.scoutignore` and
  `.grype.yaml`, documented in `SECURITY.md`. `awscli-2` imports
  docutils at startup and requires a version below 0.20; the fix is in
  0.23.1. Release 1.0.15 already shipped the same package.

### Added

- `test/08-postgres-server.bats`: a real `DB_VOLUME` backup of a
  digest-pinned `postgres:16` server, with the dump read back out of the
  archive. The earlier suites stub `pg_dump`, which is why they missed
  the version mismatch.

## [1.0.16] - 2026-12-15

### Security

- Moved both Go builder stages from `golang:1.27.4-alpine` to
  `golang:1.27.5-alpine` (Dependabot #34).

## [1.0.15] - 2026-12-06

### Security

- Replaced `awscli-2`'s `python3-urllib3` 1.25.10 RPM (the latest
  AL2023 build) with urllib3 2.6.3 from PyPI, the newest release
  `awscli-2` accepts and the newest that supports Python 3.9. This
  clears the Docker Scout HIGH findings against 1.25.10 (CVE-2021-33503,
  CVE-2023-43804, CVE-2025-66418, CVE-2025-66471, CVE-2026-21441).
- Added `.scoutignore` and matching `.trivyignore` and `.grype.yaml`
  entries for the four HIGH urllib3 2.6.3 findings (CVE-2026-44431,
  CVE-2026-44432, CVE-2026-97687, CVE-2026-97689). Each is fixed only in
  urllib3 2.7.0 or 2.8.0, which require Python 3.10 or later. Removed
  the `.grype.yaml` entry for the replaced RPM.
- Updated `SECURITY.md` with the current scanner posture.

### Changed

- Regenerated `build`, `include/logging`, `include/logging.md`, and
  `test/staging` from the 1121-citrus generator. `build` now gates on
  Docker Scout HIGH/CRITICAL findings, honoring `.scoutignore`.

## [1.0.14] - 2026-11-16

### Security

- Added `--releasever=latest` to the image's `dnf upgrade` and
  `dnf install`. AL2023 locks `dnf` to the base image's release, so the
  image could not reach the fixed `glibc`, `rpm`/`python3-rpm`, and
  `sqlite-libs` builds. This resolves all 39 gating Trivy HIGH findings
  (CVE-2026-86805, CVE-2026-103242, CVE-2026-84837, CVE-2026-95519,
  CVE-2026-95520, CVE-2026-95521, CVE-2026-119371, CVE-2026-119372,
  CVE-2026-119373, CVE-2026-119375, CVE-2026-119376, CVE-2026-119378)
  without requiring a new `aws-backup-base` image.
- Removed all 13 `.trivyignore` entries; the fixed RPMs are now
  installed and an unfiltered Trivy scan reports zero findings.
- Bumped the `supercronic-builder` and `docker-cli-builder` stages to
  `golang:1.27.4-alpine`, resolving the Go `stdlib` advisory fixed in
  Go 1.27.4 (Docker Scout CVE-2026-97054).
- Added static Dockerfile tests for the `--releasever=latest` flag and
  the Go builder version.
- Updated `SECURITY.md` with the current scanner posture and the
  remaining Docker Scout-only finding (an `lvm2` version-scheme false
  positive).
- Pinned the base image to `aws-backup-base` 1.2.3 by multi-arch index
  digest (`sha256:dc4c176e...b2b14852`) instead of `:latest`, so publishing
  a new base image cannot change what a commit builds. 1.2.3 carries Go
  1.27.4 `supercronic`, clearing the Docker Scout-only CVE-2026-97054
  finding from the overwritten base layer. A static test enforces the pin.

## [1.0.13] - 2026-10-29

### Security

- Rebuilt against `aws-backup-base:1.2.2` (AL2023 digest refreshed to
  2026-10-28), resolving every previously-suppressed `postgresql15` /
  `postgresql15-private-libs` CVE (23 entries removed from `.trivyignore`)
  now that `dnf upgrade` pulls PostgreSQL `15.19-1.amzn2023.0.1`.
- Fixed a `GOTOOLCHAIN=go1.27.1` pin in the `supercronic-builder` stage that
  silently overrode the `golang:*-alpine` builder image tag and froze the
  compiled `supercronic` binary's embedded Go stdlib. Bumped the
  `supercronic-builder` and `docker-cli-builder` stages to
  `golang:1.27.3-alpine`, `SUPERCRONIC_VERSION` to `v0.2.49`, and changed the
  pin to `GOTOOLCHAIN=local`, resolving 2 CRITICAL and 11 HIGH/MEDIUM Go
  stdlib findings in the `docker` and `supercronic` gobinaries.
- Added a `.grype.yaml` suppression for `urllib3` `GHSA-q2q7-5pp4-w6pg`
  (`CVE-2021-33503`, AL2023 confirmed "Not Affected") and removed the
  now-stale `glibc`/`python3` entries it replaces.
- Removed `.trivyignore` entries resolved by the `aws-backup-base:1.2.2`
  digest refresh (`gnutls`, misattributed `libcap`, `libsolv`,
  `openssl-fips-provider-latest`/`openssl-libs`, `glib2`, `libacl`,
  `supercronic` Go stdlib) and mirrored the base image's current unfixed set
  (`ca-certificates`, `curl`/`curl-minimal`/`libcurl-minimal`,
  `cyrus-sasl`/`cyrus-sasl-lib`, `libcap`, `pcre2`/`pcre2-syntax`,
  `python3`/`python3-libs`).
- Documented in `SECURITY.md` that Trivy's cached DB can lag Grype/Docker
  Scout within the same `./build` run, and that `urllib3`'s `CVE-2024-37891`
  remains an unconfirmed, undocumented finding pending ALAS verification.
- Added `.trivyignore`/`SECURITY.md` coverage for `CVE-2026-114406`
  (`ca-certificates`, HIGH), surfaced by the staging Trivy gate on
  2026-10-29. Fix version `2025.2.76-1.0.amzn2023.0.5` is not yet present
  in the AL2023 repository mirror (confirmed via three separate
  `dnf list --showduplicates` checks, including a `--no-cache --pull`
  rebuild), so this is a repo-mirror lag, not a stale build cache.

## [1.0.12] - 2026-07-23

### Security

- Mirrored the glib2/libacl/python3 AL2023 batch
  (`CVE-2026-58010`–`CVE-2026-58016`, `CVE-2026-54369`, `CVE-2026-54370`,
  `CVE-2026-0864`, `CVE-2026-11940`, `CVE-2026-11972`, `CVE-2026-3276`,
  `CVE-2026-9669`) into this repo's own `.trivyignore`/`SECURITY.md`.
  Already suppressed in `aws-backup-base`'s own `.trivyignore` (reviewed
  2026-07-21) but not previously mirrored here; suppression is a
  scan-time parameter, not inherited from the base image. No dependency
  or code changes.

## [1.0.11] - 2026-07-11

### Changed

- `src/common-functions` now sources generator-managed includes
  (`include/logging` and `include/path`) while preserving
  compatibility wrappers (`is_true`, `is_false`, and
  `touch_healthcheck_startup_marker`).
- `Dockerfile` now copies `include/logging` and `include/path` into
  `/usr/local/include/` so shared helper loading works in runtime
  containers, not only host-side tests.

### Added

- Generator-managed `include/path` helper include to align with the
  current citrus build-template model.

## [1.0.10] - 2026-07-10

### Fixed

- Eliminate the inherited `supercronic` Go stdlib scan finding by building the
  binary from source in the child image

### Changed

- Keep the child image on the shared `aws-backup-base` runtime while replacing
  the inherited `supercronic` binary with a source-built copy

## [1.0.9] - 2026-07-10

### Fixed

- Remove temporary `urllib3` Trivy suppressions that were tied to the retired
  child-image Python overlay
- Update `SECURITY.md` scanner posture notes to match the current base-inherited
  finding model and release-readiness checks

### Changed

- Build the Docker CLI from source (`docker/cli` v29.6.1 with Go 1.26.5) in a
  dedicated builder stage instead of copying it from the prebuilt `docker:cli`
  image
- Drop child-image Python package overlay logic (`python3-pip`, `idna`,
  `urllib3`) and rely on the shared `awscli-2` runtime from `aws-backup-base`

## [1.0.8] - 2026-06-09

### Fixed

- Suppress newly surfaced unfixable AL2023 HIGH CVEs in `.trivyignore` for
  local staging and CI Trivy gates
- Update security triage documentation to reflect current AL2023 package
  availability constraints and temporary suppression policy

### Changed

- Refine `build` advisory tooling: pin `scc` image tag to `v3.7.0`, call `scc`
  explicitly, simplify `test/run-all` env invocation, and replace the
  code-maat churn stage with a git+awk churn summary

## [1.0.7] - 2026-06-09

### Fixed

- Restore targeted Trivy suppressions for GitHub CI builds that still consume a
  published `aws-backup-base:latest` image lagging behind the rebuilt local base
- Document scanner and CVE triage status, including the distinction between
  local rebuilt-base validation and published-base CI behavior

### Added

- Add metrics, security, and churn advisory stages to the `build` pipeline

### Changed

- Bump `actions/checkout` from `6.0.2` to `6.0.3`
- Bump `shared-github-workflows` pin to `65524d3e65ab`

## [1.0.6] - 2026-05-04

### Fixed

- Auto-detect `.trivyignore` in staging Trivy scan: `_TRIVY_IGNOREFILE` defaulted
  to empty; now defaults to `.trivyignore`, matching `build` auto-detection
- Suppress unfixable AL2023 CVEs in `build` scan: conditionally mount `.trivyignore`
  and pass `--ignorefile` when present; add entries for CVE-2026-4046 (glibc) and
  CVE-2026-3644, CVE-2026-4786, CVE-2026-6100 (python3/cpython)

### Added

- Add `gitleaks` CI workflow for secret scanning
- Regenerate `build` and `test/staging` scripts with gitleaks advisement support
  and dive output filter

## [1.0.5] - 2026-05-01

### Fixed

- Mount `.trivyignore` into the Trivy container (`build` and
  `test/staging`) so unfixed AL2023 CVEs are suppressed correctly;
  without the mount the ignore file was silently skipped and the
  gating scan failed
- Add `.trivyignore` entries for CVE-2026-4046 (glibc) and
  CVE-2026-3644, CVE-2026-4786, CVE-2026-6100 (python3/cpython) —
  fix versions identified by Trivy but not yet available in the
  AL2023 package repositories

## [1.0.4] - 2026-04-27

### Changed

- Migrate base image from Alpine to Amazon Linux 2023 (AL2023); replace
  `apk` with `dnf`; switch runtime packages to AL2023 equivalents
- Bump `shared-github-workflows` CI SHA pin to `b06a3294`
- Switch Dependabot schedule from weekly to daily; update Docker ecosystem
  comment to reflect `docker:cli` builder stage (not Alpine base)
- Bump Alpine 3.22 → 3.23 (captured before AL2023 migration)

### Added

- Staging test: add `--dryrun`, `--advise`, and `--cache` options

## [1.0.3] - 2026-04-26

### Notes

See git log for details.

## [1.0.2] - 2026-04-26

### Notes

See git log for details.

## [1.0.1] - 2026-04-25

### Notes

See git log for details.

## [1.0.0] - 2026-04-12

### Notes

See git log for details.

## [0.0.1] - 2026-04-12

### Added

- Dockerfile: Alpine 3.22, non-root user (UID 10001), OCI labels,
  packages: aws-cli, bash, bzip2, bzip3, docker-cli, gnupg, gzip,
  lzop, pigz, postgresql-client, py3-cryptography, py3-urllib3, xz, zip
- `pg-volume-backup` CLI: volume discovery, pg_dump and raw-tar pipelines,
  SHA-256, compression (bzip2/gzip/xz/lzop/pigz/none), GPG symmetric
  encryption, `aws s3 mv` upload, `--dry-run` mode
- `startup`: container entrypoint — resolves `_FILE` secrets, writes `.env`,
  installs crontab, runs `crond -l 2 -f`
- `backup`: cron service script — sources `.env`, delegates to `pg-volume-backup`
- `healthcheck`: verifies `crond` running and crontab configured
- `common-functions`: shared logging helpers
- `build` script: lint → build → test → scan → advise → push
- Test suite (71 tests): CLI contracts, required-var validation, all
  compression modes, GPG encryption and decryption, archive naming and
  integrity, healthcheck scenarios, Dockerfile static analysis
- CI: `.github/workflows/ci.yml` using shared reusable workflows
- Release automation: `release-please` configuration
- Documentation: README, SECURITY, CONTRIBUTING, src/bin/README,
  test/README, test/TESTING

[Unreleased]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.17...HEAD
[1.0.17]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.16...v1.0.17
[1.0.16]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.15...v1.0.16
[1.0.15]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.14...v1.0.15
[1.0.14]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.13...v1.0.14
[1.0.13]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.12...v1.0.13
[1.0.12]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.11...v1.0.12
[1.0.11]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.10...v1.0.11
[1.0.10]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.9...v1.0.10
[1.0.9]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.8...v1.0.9
[1.0.8]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.7...v1.0.8
[1.0.7]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.6...v1.0.7
[1.0.6]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.5...v1.0.6
[1.0.5]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.4...v1.0.5
[1.0.4]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.3...v1.0.4
[1.0.3]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.2...v1.0.3
[1.0.2]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.1...v1.0.2
[1.0.1]: https://github.com/1121citrus/pg-volume-backup/compare/v1.0.0...v1.0.1
[1.0.0]: https://github.com/1121citrus/pg-volume-backup/compare/v0.0.1...v1.0.0
[0.0.1]: https://github.com/1121citrus/pg-volume-backup/releases/tag/v0.0.1
