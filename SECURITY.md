# Security considerations

This document describes the security model, known limitations, and recommended
hardening steps for `pg-volume-backup`.

## Threat model

The service runs as a scheduled container that:

1. Optionally stops labeled Docker Compose services to quiesce volumes.
2. Runs `pg_dump` against a PostgreSQL instance over the internal network,
   or tars raw Docker volumes.
3. Optionally compresses and encrypts archives with GPG (AES-256).
4. Uploads archives and SHA-256 checksums to an S3 bucket.

Trusted components: the container host, the Docker daemon, the internal
network path to PostgreSQL, the S3 bucket (access-controlled by IAM), and
the Docker socket (used only to stop/start labeled containers).

## Credential handling

All credentials — AWS access keys, GPG passphrase, database password — are
supplied via Docker secrets mounted at `/run/secrets/`.  The `_FILE` variant
of each variable reads the secret file at startup rather than accepting the
value as a plain environment variable.

**Never pass credentials as plain environment variables in production.**
Plain env vars are visible in `docker inspect` output and process listings.

The `startup` script redacts `DB_PASSWORD` and `GPG_PASSPHRASE` from log
output before writing them to the env file.

## Docker socket exposure

Stopping and restarting labeled containers requires the Docker socket
(`/var/run/docker.sock`).  The socket grants root-equivalent access to the
Docker daemon.  Mitigations:

- Mount the socket read-write only when container stop/start is required.
- If all volumes use `pg_dump` (no raw-tar volumes), the socket mount can
  be omitted entirely.
- Restrict which containers the backup service can reach via Docker network
  isolation.

## S3 hardening recommendations

- Use a dedicated IAM user or role with the minimum required permissions:
  `s3:PutObject` and `s3:GetObject` for the backup bucket prefix.
- Use a separate IAM credential for `rotate-aws-backups` with only
  `s3:DeleteObject` and `s3:ListBucket`.
- Enable S3 bucket versioning and MFA Delete for additional protection
  against accidental or malicious deletion.
- Consider enabling S3 server-side encryption (SSE-S3 or SSE-KMS) as a
  second layer alongside GPG client-side encryption.

## Reporting vulnerabilities

Report vulnerabilities through the
[GitHub Security tab](https://github.com/1121citrus/pg-volume-backup/security).

## Scanner status and CVE triage

As of 2026-11-15, the runtime image was re-validated against Trivy, Grype,
and Docker Scout with freshly downloaded vulnerability databases, still
built on `aws-backup-base` 1.2.3 (pinned by digest) and upgraded in place with
`dnf upgrade --releasever=latest`.

### Remediation completed (2026-11-15)

- Added `--releasever=latest` to this image's own `dnf upgrade` and
  `dnf install`. AL2023 locks `dnf` to the release of the image it runs
  in, so the plain `dnf upgrade` could not reach fixes published after
  `aws-backup-base:latest` was pushed. The flag lets this image reach
  green on its own without waiting for (or pushing) a new base image.
  This resolved all 39 gating Trivy HIGH findings: `glibc` /
  `glibc-common` / `glibc-minimal-langpack` (`CVE-2026-86805`), the
  `rpm` family and `python3-rpm` (`CVE-2026-103242`, `CVE-2026-84837`,
  `CVE-2026-95519`, `CVE-2026-95520`, `CVE-2026-95521`), and
  `sqlite-libs` (`CVE-2026-119371`, `CVE-2026-119372`,
  `CVE-2026-119373`, `CVE-2026-119375`, `CVE-2026-119376`,
  `CVE-2026-119378`)
- Removed all 13 `.trivyignore` entries (`ca-certificates`,
  `curl-minimal`, `cyrus-sasl-lib`, `libcap`, `pcre2`, `python3`): the
  fixed RPMs are now installed, and an unfiltered Trivy scan (no ignore
  file, all severities, including unfixed) reports zero findings
- Bumped the `supercronic-builder` and `docker-cli-builder` stages to
  `golang:1.27.4-alpine`, resolving the Go `stdlib` advisory fixed in
  Go 1.27.4 (Docker Scout `CVE-2026-97054`) in both gobinaries

### Remediation completed (2026-10-28)

- Rebuilt against `aws-backup-base:1.2.2` (AL2023 digest refreshed to
  2026-10-28), whose `dnf upgrade` now pulls PostgreSQL
  `15.19-1.amzn2023.0.1` — resolving every previously-suppressed
  `postgresql15` / `postgresql15-private-libs` CVE (23 entries removed from
  `.trivyignore`)
- Fixed the same `GOTOOLCHAIN` pinning defect `aws-backup-base` had already
  fixed in its own builder: this image's `supercronic-builder` stage
  hardcoded `GOTOOLCHAIN=go1.27.1`, which silently overrode the builder
  image tag and froze the compiled `supercronic` binary's embedded Go
  stdlib regardless of how recent `golang:*-alpine` was. Bumped both the
  `supercronic-builder` and `docker-cli-builder` stages to
  `golang:1.27.3-alpine`, bumped `SUPERCRONIC_VERSION` to `v0.2.49`, and
  changed `GOTOOLCHAIN=go1.27.1` to `GOTOOLCHAIN=local`. This resolved 2
  CRITICAL and 11 HIGH/MEDIUM Go stdlib findings that Grype and Docker
  Scout attributed to both the `docker` and `supercronic` gobinaries (none
  of which Trivy had flagged — its cached DB predated the advisories; see
  "Scanner DB freshness" below)
- Added a Grype suppression for `urllib3` `GHSA-q2q7-5pp4-w6pg`
  (`CVE-2021-33503`), mirroring `aws-backup-base`'s own `.grype.yaml`: AL2023
  confirmed "Not Affected"
- Removed the now-stale `.grype.yaml` entries for `glibc` / `glibc-common` /
  `glibc-minimal-langpack` (`CVE-2026-4046`) and `python3` / `python3-libs`
  (`CVE-2026-3644`, `CVE-2026-4786`, `CVE-2026-6100`) — a fresh Grype scan no
  longer reports any of them against the current package versions
- Removed the now-stale `.trivyignore` entries resolved by the
  `aws-backup-base:1.2.2` AL2023 digest refresh: `gnutls`, the
  misattributed-`libcap` Go stdlib batch, `libsolv`,
  `openssl-fips-provider-latest` / `openssl-libs`, `glib2`, and `libacl`
- Removed the `supercronic` Go stdlib suppression (`CVE-2026-42504`); the
  toolchain fix above resolves it

### Scanner DB freshness

Trivy's cached CVE database can lag what Grype or Docker Scout report, even
within the same build run, because `./build` only re-downloads it when the
cache volume is completely empty. A stale cache can make Trivy report a
clean image that a fresh scan would not — this happened during the
2026-10-28 remediation pass. Before relying on a Trivy "0 findings" result
for a security decision, re-run with `./build --cache 'reset=all'` (or at
least `--cache 'reset=trivy'`) to confirm the DB itself is current.

### Current scanner posture (2026-12-22)

`./build` gates on all three scanners: a HIGH/CRITICAL finding fails the
build unless it is a reviewed entry in `.trivyignore`, `.grype.yaml`, or
`.scoutignore`. Each entry is listed below.

- Trivy (HIGH/CRITICAL): four findings, all `urllib3` 2.6.3, all in
  `.trivyignore`. Trivy does not report the `docutils` finding
- Grype (HIGH/CRITICAL): the same four findings (GHSA identifiers) and
  `docutils` 0.16, all in `.grype.yaml`
- Docker Scout (HIGH/CRITICAL): the same five findings, all in
  `.scoutignore`

### Remaining findings and why they remain

#### urllib3 2.6.3 — capped by awscli-2 and Python 3.9

`awscli-2` runs on the system Python 3.9 and requires urllib3. The image
replaces the `python3-urllib3` 1.25.10 RPM (the latest AL2023 build) with
urllib3 2.6.3 from PyPI: the newest release `awscli-2` accepts
(`python3.9dist(urllib3) <= 2.6.3`) and the newest that supports Python
3.9. This removes every finding against 1.25.10. The four HIGH findings
below are fixed only in urllib3 2.7.0 and 2.8.0, which require Python 3.10
or later. The AWS CLI connects only to AWS endpoints over HTTPS.

| CVE (Grype GHSA) | Package | Why it remains |
| --- | --- | --- |
| `CVE-2026-44431` (`GHSA-mf9v-mfxr-j63j`), `CVE-2026-44432` (`GHSA-qccp-gfcp-xxvc`) | `urllib3` 2.6.3 | Fixed in 2.7.0, which requires Python 3.10+; `awscli-2` caps urllib3 at 2.6.3 |
| `CVE-2026-97687` (`GHSA-vxq7-64xx-v4gw`), `CVE-2026-97689` (`GHSA-8988-9cw3-xx77`) | `urllib3` 2.6.3 | Fixed in 2.8.0, which requires Python 3.10+; `awscli-2` caps urllib3 at 2.6.3 |

#### docutils 0.16 — capped by awscli-2

`awscli-2` imports `docutils` at startup, so the `python3-docutils` RPM
cannot be removed: without it every `aws` command fails. The installed
`0.16-4.amzn2023.0.3` is the newest AL2023 build
(`dnf --releasever=latest list --showduplicates python3-docutils`). The
fix is only in docutils 0.23.1, and `awscli-2` requires
`python3.9dist(docutils) >= 0.10` with `< 0.20`. The AWS CLI uses
docutils only to render `aws help` from its own bundled documentation.
This image never runs `aws help` and processes no untrusted
reStructuredText.

| CVE (Grype GHSA) | Package | Why it remains |
| --- | --- | --- |
| `CVE-2026-144963` (`GHSA-c3cf-rq9c-2hg9`) | `docutils` 0.16 (`python3-docutils`) | Fixed in 0.23.1; `awscli-2` requires docutils below 0.20 |

#### Docker Scout only, below the gate — not fixable in this repository

| CVE | Package | Why it remains |
| --- | --- | --- |
| `CVE-2026-19617` (MEDIUM) | `lvm2` / `device-mapper-libs` | False positive. Scout compares the `device-mapper-libs` version (`1.02.185-1.amzn2023.0.6`) against the `lvm2` source package version. The installed RPM is built from `lvm2-2.03.16-1.amzn2023.0.6.src.rpm`, which is the fixed version Scout names |
| `CVE-2024-3651`, `CVE-2026-45409` | `idna` 2.10 (`python3-idna`) | False positives. AL2023 backports fixes without changing the `2.10` version string; each is listed as fixed in `rpm -q --changelog python3-idna` |

### Revalidation guidance

When upstreams move, re-run these checks before changing the shared base image
or introducing new runtime dependencies:

- `./build --cache 'reset=all' --advise all`
- `docker scout quickview 1121citrus/pg-volume-backup:latest`
- `docker scout cves --only-vuln-packages 1121citrus/pg-volume-backup:latest`

If `aws-backup-base` publishes a newer AL2023 digest, AL2023 ships a newer
`awscli-2`, or the base image moves to Python 3.10 or later, raise
`AWSCLI_URLLIB3_VERSION` in the Dockerfile as far as `awscli-2` allows and
remove the exception entries the new version fixes. When AL2023 ships a
`python3-docutils` build with the CVE-2026-144963 fix, or an `awscli-2`
that accepts docutils 0.23.1 or later, remove that entry too.
