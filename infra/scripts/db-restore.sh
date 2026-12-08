#!/usr/bin/env bash
# db-restore.sh <backup.dump> --yes [--db <name>]   (installed as `devops-db-restore`)
#
# Emergency restore of a db-backup.sh archive into the production database
# (default) or another one. A safety backup of the current state is taken first,
# and the restore runs in a single transaction: it either fully succeeds or
# changes nothing.
#
# Tip: stop the blocklist-service containers first if they hold long-running
# transactions:  docker stop $(docker ps -q --filter label=com.docker.compose.service=blocklist-service)
source "$(dirname "$(readlink -f "$0")")/../lib/common.sh"
load_env
require_docker

file="" yes=0 db=$PROD_DB
while [[ $# -gt 0 ]]; do
    case "$1" in
        --yes) yes=1 ;;
        --db)  db=${2:?--db needs a name}; shift ;;
        -h|--help) sed -n '2,11p' "$0"; exit 0 ;;
        *)     file=$1 ;;
    esac
    shift
done
[[ -n $file && -f $file ]] || die "usage: db-restore.sh <backup.dump> --yes [--db name]"
valid_ident "$db"
[[ $yes == 1 ]] || die "this overwrites database '$db' -- re-run with --yes"
container_running "$PG_CONTAINER" || die "database container '$PG_CONTAINER' is not running"

if [[ -f $file.sha256 ]]; then
    ( cd "$(dirname "$file")" && sha256sum -c --quiet "$(basename "$file").sha256" ) \
        || die "checksum mismatch for $file"
fi
docker exec -i "$PG_CONTAINER" pg_restore --list < "$file" > /dev/null || die "$file is not a valid archive"

log "safety backup of current $db"
BACKUP_DB=$db "$(dirname "$(readlink -f "$0")")/db-backup.sh" pre-restore >/dev/null

log "restoring $file into $db"
docker exec -i "$PG_CONTAINER" pg_restore -U postgres --clean --if-exists \
    --single-transaction --exit-on-error -d "$db" < "$file"
log "restore complete"
