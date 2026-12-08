#!/usr/bin/env bash
# PostgreSQL, managed OUTSIDE the application's docker-compose: a long-lived
# container with a named volume, so blue/green deployments never touch the data.
#
# Creates (idempotently) two isolated databases:
#   $PROD_DB  owned by $PROD_DB_USER   -- production
#   $TEST_DB  owned by $TEST_DB_USER   -- pipeline tests (see scripts/db-reset-test.sh)
# Neither role can connect to the other's database.
#
# The major version is pinned (major upgrades need dump/restore). To pick up a new
# minor/patch release:  PG_UPGRADE=1 setup/30-postgres.sh   (takes a backup first).
source "$(dirname "$0")/../lib/common.sh"
require_root
load_env
require_docker
require_vars PG_SUPERUSER_PASSWORD BLOCK_DB_PASSWORD BLOCK_TEST_DB_PASSWORD
valid_secret PG_SUPERUSER_PASSWORD
valid_secret BLOCK_DB_PASSWORD
valid_secret BLOCK_TEST_DB_PASSWORD
for n in "$PROD_DB" "$PROD_DB_USER" "$TEST_DB" "$TEST_DB_USER"; do valid_ident "$n"; done
[[ $PROD_DB != "$TEST_DB" && $PROD_DB_USER != "$TEST_DB_USER" ]] || die "prod and test DB/user must differ"

# Superuser password as a file (POSTGRES_PASSWORD_FILE) rather than an env var, so
# it does not show up in `docker inspect`. The secrets dir is root-only on the
# host; the file itself must be readable by the postgres user in the container.
secret="$DEVOPS_ROOT/secrets/pg_superuser_password"
install -d -m 0700 "$DEVOPS_ROOT/secrets"
( umask 022; printf '%s' "$PG_SUPERUSER_PASSWORD" > "$secret" )

docker volume create "$PG_VOLUME" >/dev/null
docker pull -q "$PG_IMAGE" >/dev/null || warn "could not pull $PG_IMAGE, using local copy"

run_postgres() {
    docker run -d --name "$PG_CONTAINER" \
        --restart unless-stopped \
        --network "$NET_DB" \
        --shm-size 128m --memory 512m \
        -e POSTGRES_PASSWORD_FILE=/run/secrets/pg_superuser_password \
        -v "$secret:/run/secrets/pg_superuser_password:ro" \
        -v "$PG_VOLUME:/var/lib/postgresql/data" \
        --health-cmd "pg_isready -U postgres -d postgres" \
        --health-interval 5s --health-timeout 3s --health-retries 10 \
        --label devops.role=database \
        "$PG_IMAGE" >/dev/null
}

if ! container_exists "$PG_CONTAINER"; then
    log "Starting new Postgres container ($PG_IMAGE)"
    run_postgres
elif [[ $(container_image_id "$PG_CONTAINER") != "$(image_id "$PG_IMAGE")" ]]; then
    if [[ ${PG_UPGRADE:-0} == 1 ]]; then
        log "Upgrading Postgres container to the latest $PG_IMAGE"
        container_running "$PG_CONTAINER" || docker start "$PG_CONTAINER" >/dev/null
        wait_healthy "$PG_CONTAINER" 60
        "$(dirname "$0")/../scripts/db-backup.sh" pre-pg-upgrade >/dev/null
        docker stop -t 30 "$PG_CONTAINER" >/dev/null
        docker rm "$PG_CONTAINER" >/dev/null
        run_postgres
    else
        warn "a newer $PG_IMAGE is available -- run with PG_UPGRADE=1 to apply it"
        container_running "$PG_CONTAINER" || docker start "$PG_CONTAINER" >/dev/null
    fi
else
    container_running "$PG_CONTAINER" || docker start "$PG_CONTAINER" >/dev/null
fi

wait_healthy "$PG_CONTAINER" 90

# Roles and databases. Passwords go through stdin (not argv) and are validated
# as alphanumeric above, so the quoting below is safe.
psql_admin postgres <<SQL
\set prod_pw '$BLOCK_DB_PASSWORD'
\set test_pw '$BLOCK_TEST_DB_PASSWORD'
SELECT 'CREATE ROLE $PROD_DB_USER LOGIN' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$PROD_DB_USER') \gexec
SELECT 'CREATE ROLE $TEST_DB_USER LOGIN' WHERE NOT EXISTS (SELECT 1 FROM pg_roles WHERE rolname = '$TEST_DB_USER') \gexec
ALTER ROLE $PROD_DB_USER WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD :'prod_pw';
ALTER ROLE $TEST_DB_USER WITH LOGIN NOSUPERUSER NOCREATEDB NOCREATEROLE PASSWORD :'test_pw';
SELECT 'CREATE DATABASE $PROD_DB OWNER $PROD_DB_USER' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = '$PROD_DB') \gexec
SELECT 'CREATE DATABASE $TEST_DB OWNER $TEST_DB_USER' WHERE NOT EXISTS (SELECT 1 FROM pg_database WHERE datname = '$TEST_DB') \gexec
REVOKE CONNECT, TEMPORARY ON DATABASE $PROD_DB FROM PUBLIC;
REVOKE CONNECT, TEMPORARY ON DATABASE $TEST_DB FROM PUBLIC;
SQL

log "Postgres ready: $(docker exec "$PG_CONTAINER" postgres --version) -- databases $PROD_DB, $TEST_DB on network '$NET_DB' (host name: $PG_CONTAINER)"
