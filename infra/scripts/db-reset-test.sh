#!/usr/bin/env bash
# db-reset-test.sh [--from-prod]   (installed as `devops-db-reset-test`)
#
# Recreate the TEST database used by the pipeline's "deploy/test green" stage.
#   (no flag)     empty database -> migrations are tested from scratch
#   --from-prod   copy of production data -> the new migration is tested against
#                 realistic data before it ever touches production
# Production is only read (pg_dump), never modified.
source "$(dirname "$(readlink -f "$0")")/../lib/common.sh"
load_env
require_docker
valid_ident "$TEST_DB"; valid_ident "$TEST_DB_USER"; valid_ident "$PROD_DB"
[[ $TEST_DB != "$PROD_DB" ]] || die "TEST_DB must differ from PROD_DB"
container_running "$PG_CONTAINER" || die "database container '$PG_CONTAINER' is not running"

from_prod=0
[[ ${1:-} == --from-prod ]] && from_prod=1

log "recreating $TEST_DB"
psql_admin postgres <<SQL
DROP DATABASE IF EXISTS $TEST_DB WITH (FORCE);
CREATE DATABASE $TEST_DB OWNER $TEST_DB_USER;
REVOKE CONNECT, TEMPORARY ON DATABASE $TEST_DB FROM PUBLIC;
SQL

if [[ $from_prod == 1 ]]; then
    log "copying $PROD_DB -> $TEST_DB (objects owned by $TEST_DB_USER)"
    docker exec "$PG_CONTAINER" pg_dump -U postgres --format=custom --no-owner --no-privileges "$PROD_DB" \
        | docker exec -i "$PG_CONTAINER" pg_restore -U postgres --no-owner --no-privileges \
            --role="$TEST_DB_USER" --exit-on-error -d "$TEST_DB"
fi
log "test database $TEST_DB ready"
