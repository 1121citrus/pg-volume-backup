#!/usr/bin/env bats
# test/08-postgres-server.bats — back up a real PostgreSQL server.
#
# pg_dump refuses to dump a server newer than itself. The other tests stub
# pg_dump, so an image whose client was older than the server passed them
# all while every real backup failed. These tests start a pinned server
# whose major version is the Dockerfile's POSTGRESQL_MAJOR, run a real
# DB_VOLUME backup against it, and read the dump back out of the archive.
#
# Copyright (C) 2026 James Hanlon [mailto:jim@hanlonsoftware.com]
# SPDX-License-Identifier: AGPL-3.0-or-later

bats_require_minimum_version 1.5.0

# Pinned by digest so the result depends only on the commit. The tag
# matches the 1121-citrus documentation database (POSTGRES_IMAGE).
POSTGRES_SERVER_IMAGE="postgres:16.16-alpine3.24@sha256:f2f98726820d0342055351c6e9d36e705f5bfffb3dd53ff556325114b08afb6d"

# Start the server on a private network and load a marker row.
# Args:
#   None
# Returns:
#   0 when the server is ready and holds the marker row
setup_file() {
    IMAGE="${IMAGE:-1121citrus/pg-volume-backup:latest}"
    PG_TEST_NAME="pgvb-test-${BATS_ROOT_PID:-$$}-${RANDOM}"
    export IMAGE PG_TEST_NAME POSTGRES_SERVER_IMAGE

    docker network create "${PG_TEST_NAME}" > /dev/null
    docker run --detach --name "${PG_TEST_NAME}-db" \
        --network "${PG_TEST_NAME}" \
        -e POSTGRES_PASSWORD=test-password \
        -e POSTGRES_DB=probe \
        "${POSTGRES_SERVER_IMAGE}" > /dev/null

    # Wait for startup: 60 attempts, 1 s apart. The image's init phase
    # listens on a Unix socket only, so a TCP probe answers only once the
    # real server is up.
    local _
    for _ in $(seq 1 60); do
        docker exec "${PG_TEST_NAME}-db" \
            pg_isready --host=127.0.0.1 --username=postgres \
            > /dev/null 2>&1 && break
        sleep 1
    done

    docker exec "${PG_TEST_NAME}-db" \
        psql --host=127.0.0.1 --username=postgres --dbname=probe \
        --set=ON_ERROR_STOP=1 \
        --command="CREATE TABLE probe_marker (note text);" \
        --command="INSERT INTO probe_marker VALUES ('pg-volume-backup-probe');" \
        > /dev/null
}

# Remove the server and its network.
# Args:
#   None
# Returns:
#   0 always
teardown_file() {
    docker rm --force "${PG_TEST_NAME}-db" > /dev/null 2>&1 || true
    docker network rm "${PG_TEST_NAME}" > /dev/null 2>&1 || true
}

# Create a backup root holding the DB_VOLUME directory, and an output
# directory where the aws stub copies uploaded archives.
# Args:
#   None
# Returns:
#   0 always
setup() {
    WHEREAMI="${BATS_TEST_DIRNAME}"
    REPO_ROOT="$(cd "${BATS_TEST_DIRNAME}/.." && pwd)"
    chmod +x "${WHEREAMI}/bin/"*
    TEST_TMPDIR=$(mktemp -d)
    mkdir -p "${TEST_TMPDIR}/backup/db" "${TEST_TMPDIR}/output"
    chmod -R o+rwx "${TEST_TMPDIR}"
    export WHEREAMI REPO_ROOT TEST_TMPDIR
}

# Remove the per-test directories.
# Args:
#   None
# Returns:
#   0 always
teardown() {
    [[ -n "${TEST_TMPDIR:-}" ]] && rm -rf "${TEST_TMPDIR}"
    return 0
}

# Run the image's scheduled backup against the test server, uploading to
# the aws stub.
# Args:
#   None
# Returns:
#   the backup's exit status; writes its combined output to stdout
run_db_backup() {
    # shellcheck disable=SC2086
    docker run --rm ${DOCKER_RUN_ARGS:-} \
        --network "${PG_TEST_NAME}" \
        -e "PATH=/test/bin:/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin" \
        -e AWS_S3_BUCKET_NAME=test-bucket \
        -e BACKUP_ROOT=/backup \
        -e BACKUP_HOSTNAME=testhost \
        -e COMPRESSION=none \
        -e DB_VOLUME=db \
        -e "DB_HOST=${PG_TEST_NAME}-db" \
        -e DB_USER=postgres \
        -e DB_PASSWORD=test-password \
        -e DB_NAME=probe \
        -v "${WHEREAMI}/bin:/test/bin:ro" \
        -v "${TEST_TMPDIR}/backup:/backup:ro" \
        -v "${TEST_TMPDIR}/output:/output" \
        "${IMAGE}" /usr/local/bin/backup 2>&1
}

@test "server pin's major version is the Dockerfile's POSTGRESQL_MAJOR" {
    local client_major server_major
    client_major=$(sed -n 's/^ARG POSTGRESQL_MAJOR=//p' \
        "${REPO_ROOT}/Dockerfile")
    server_major=$(printf '%s\n' "${POSTGRES_SERVER_IMAGE}" \
        | sed -n 's/^postgres:\([0-9][0-9]*\)\..*/\1/p')
    echo "client=${client_major} server=${server_major}"
    [[ -n "${client_major}" ]]
    [[ "${client_major}" == "${server_major}" ]]
}

@test "running server reports the pinned major version" {
    run docker exec "${PG_TEST_NAME}-db" \
        psql --host=127.0.0.1 --username=postgres --tuples-only \
        --no-align --command="SHOW server_version_num"
    [ "$status" -eq 0 ]
    [[ "$((output / 10000))" -eq 16 ]]
}

@test "image pg_dump is the POSTGRESQL_MAJOR client" {
    run docker run --rm "${IMAGE}" pg_dump --version
    echo "output: ${output}"
    [ "$status" -eq 0 ]
    [[ "${output}" == *"(PostgreSQL) 16."* ]]
}

@test "DB_VOLUME backup of the server succeeds" {
    run run_db_backup
    echo "output: ${output}"
    [ "$status" -eq 0 ]
    [[ "${output}" != *"server version mismatch"* ]]
    [[ "${output}" == *"finish backup"* ]]
}

@test "uploaded archive holds a dump of the server's data" {
    run run_db_backup
    [ "$status" -eq 0 ]
    local archive
    archive=$(find "${TEST_TMPDIR}/output" -name '*-testhost-db-backup.tar' \
        | head -1)
    echo "archive: ${archive}"
    [[ -n "${archive}" ]]
    run tar -xOf "${archive}"
    [ "$status" -eq 0 ]
    [[ "${output}" == *"CREATE TABLE public.probe_marker"* ]]
    [[ "${output}" == *"pg-volume-backup-probe"* ]]
}
