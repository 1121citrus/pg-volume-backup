# syntax=docker/dockerfile:1

# Back up Docker volumes and PostgreSQL databases to S3.
#
# Copyright (C) 2026 James Hanlon [mailto:jim@hanlonsoftware.com]
# SPDX-License-Identifier: AGPL-3.0-or-later

# aws-backup-base 1.2.5 (AL2023 2023.12.20261102, supercronic v0.2.49 built
# with Go 1.27.5), pinned by multi-arch index digest so a new base image
# cannot change what a given commit builds. This image replaces the base's
# supercronic, but the base layer's copy is still scanned, so the base's
# Go version matters too.
ARG BASE_IMAGE=1121citrus/aws-backup-base@sha256:0f51d6804ea9338b1f5ebcef8d2cd9ccc9c225fc5059cb2bd5079d9eaeedac92

# ── Supercronic build stage ────────────────────────────────────────────────
# Build supercronic from source so the final image does not inherit the base
# image's Go stdlib scan data.
FROM golang:1.27.5-alpine AS supercronic-builder

ARG SUPERCRONIC_VERSION=v0.2.49

# GOTOOLCHAIN=local keeps the build on whatever Go ships in the pinned
# builder image above; a hardcoded version here would silently override
# the builder image tag and freeze the compiled binary on a stale Go
# stdlib regardless of how recent the image is.
# hadolint ignore=DL3018
RUN GOTOOLCHAIN=local CGO_ENABLED=0 go install github.com/aptible/supercronic@${SUPERCRONIC_VERSION}

# ── Docker CLI build stage ─────────────────────────────────────────────────
# Build the Docker CLI from source in GOPATH mode so the final image does not
# inherit the prebuilt binary's stale Go stdlib scan data.
FROM golang:1.27.5-alpine AS docker-cli-builder

WORKDIR /tmp/gopath/src/github.com/docker/cli

# hadolint ignore=DL3018
RUN apk add --no-cache git \
    && git clone --branch v29.6.1 --depth 1 \
        https://github.com/docker/cli.git \
        . \
    && GOPATH=/tmp/gopath GO111MODULE=off CGO_ENABLED=0 \
        /usr/local/go/bin/go build -o /go/bin/docker ./cmd/docker

# ── Final image ────────────────────────────────────────────────────────────
# hadolint ignore=DL3006
FROM ${BASE_IMAGE}

SHELL ["/bin/bash", "-o", "pipefail", "-c"]

ARG VERSION=dev
ARG GIT_COMMIT=unknown
ARG BUILD_DATE=unknown
ARG UID=10001

# OCI image annotations (https://github.com/opencontainers/image-spec/blob/main/annotations.md)
LABEL org.opencontainers.image.title="pg-volume-backup" \
      org.opencontainers.image.description="Back up Docker volumes and PostgreSQL databases to S3" \
      org.opencontainers.image.url="https://github.com/1121citrus/pg-volume-backup" \
      org.opencontainers.image.source="https://github.com/1121citrus/pg-volume-backup" \
      org.opencontainers.image.vendor="1121 Citrus Avenue" \
      org.opencontainers.image.authors="James Hanlon <jim@hanlonsoftware.com>" \
      org.opencontainers.image.licenses="AGPL-3.0-or-later" \
      org.opencontainers.image.version="${VERSION}" \
      org.opencontainers.image.revision="${GIT_COMMIT}" \
      org.opencontainers.image.created="${BUILD_DATE}"

# Install required utilities and configure environment.
# bzip3 and pixz are not available in AL2023; gzip, bzip2, xz, lzop, and pigz
# cover all common backup compression scenarios.
# --releasever=latest: AL2023 locks dnf to the release of the image this
# builds on, so a plain `dnf upgrade` cannot reach security fixes published
# after aws-backup-base was last pushed. This keeps the image patched
# without waiting for (or pushing) a new base image.
#
# awscli-2 (from aws-backup-base) runs on the system Python 3.9 and
# depends on python3-urllib3, whose latest AL2023 build is 1.25.10.
# Docker Scout gates that version on seven HIGH CVEs. awscli-2's own RPM
# requirement accepts urllib3 from 1.25.4 through 2.6.3, so the RPM is
# replaced (`rpm -e --nodeps`, as for setuptools below) by urllib3 2.6.3
# from PyPI, installed with a temporary python3-pip. 2.6.3 is the newest
# version awscli-2 accepts, and urllib3 2.7.0+ requires Python 3.10+; the
# CVEs fixed only in 2.7.0/2.8.0 are reviewed entries in .scoutignore,
# .trivyignore, and .grype.yaml. The import check and `aws --version`
# fail the build if the replacement breaks the CLI.
ARG AWSCLI_URLLIB3_VERSION=2.6.3
#
# pg_dump refuses to dump a server newer than itself ("aborting because
# of server version mismatch"), and a dump made by a newer pg_dump can
# carry settings an older server rejects on restore. So the client's
# major version matches the PostgreSQL server this image backs up
# (postgres:16 for the 1121-citrus documentation stack). Build with
# --build-arg POSTGRESQL_MAJOR=N for another server. The version check
# below fails the build if AL2023 installs a different major version.
ARG POSTGRESQL_MAJOR=16
# hadolint ignore=DL3041
RUN set -eux; \
    dnf upgrade -y --quiet --releasever=latest \
    && dnf install -y --quiet --releasever=latest \
        bzip2 \
        gnupg2 \
        gzip \
        lzop \
        pigz \
        "postgresql${POSTGRESQL_MAJOR}" \
        xz \
        zip \
        python3-pip \
    && rpm -e --nodeps python3-urllib3 \
    && python3 -m pip install --no-cache-dir --no-deps \
        --target /usr/lib/python3.9/site-packages \
        "urllib3==${AWSCLI_URLLIB3_VERSION}" \
    && python3 -c "import urllib3, sys; sys.exit(urllib3.__version__ != '${AWSCLI_URLLIB3_VERSION}')" \
    && rpm -e --nodeps python3-pip \
    && aws --version \
    && pg_dump --version \
    && pg_dump --version | grep -q " ${POSTGRESQL_MAJOR}\\." \
    && dnf remove -y 'perl*' python3-pygments \
    && rpm -e --nodeps python3-setuptools python3-setuptools-wheel \
    && useradd \
        --create-home --shell /sbin/nologin \
        --uid "${UID}" pg-volume-backup \
    && install -d -m 0700 -o pg-volume-backup \
        /home/pg-volume-backup/.gnupg \
    && install -m 0600 -o pg-volume-backup /dev/null \
        /home/pg-volume-backup/.gnupg/pubring.kbx \
    && install -d -m 755 /var/spool/cron \
    && install -d -m 0755 -o pg-volume-backup /var/spool/cron/crontabs \
    && mkdir -pv /usr/local/include/bash \
    && ln -sf /usr/local/include/common-functions \
        /usr/local/include/bash/common-functions \
    && mkdir -p /usr/local/share/pg-volume-backup \
    && printf '%s\n' "${VERSION}" \
        > /usr/local/share/pg-volume-backup/version \
    && dnf clean all \
    && rm -rf /var/cache/dnf

COPY --from=supercronic-builder --chmod=755 /go/bin/supercronic /usr/local/bin/supercronic
COPY --from=docker-cli-builder --chmod=755 /go/bin/docker /usr/local/bin/docker

COPY --chmod=755 ./src/bin/* /usr/local/bin/
COPY --chmod=644 ./include/logging ./include/path /usr/local/include/

# Numeric uid (the ARG UID default) so a runtime can verify the user is
# not root without reading /etc/passwd (hadolint DL3066).
USER 10001

HEALTHCHECK --interval=30s --timeout=3s --start-period=10s --retries=3 \
    CMD [ "/usr/local/bin/healthcheck" ]

CMD [ "/usr/local/bin/startup" ]
