#!/usr/bin/env bash
# db-backup.sh [label]   (installed as `devops-db-backup`)
#
# Verified backup of the PRODUCTION database. Run by the pipeline before every
# deployment (label e.g. pre-deploy-$CI_COMMIT_SHORT_SHA) and nightly by cron.
#
#   stdout     path of the new backup (nothing else), e.g.
#              /srv/devops/backups/blocklist_20261103T201500Z_pre-deploy-1a2b3c4d.dump
#   exit != 0  NO valid backup exists -> the pipeline must NOT run migrations.
#
# Each backup is a pg_dump custom-format archive, checked with `pg_restore --list`
# (and, with BACKUP_VERIFY_RESTORE=1, by a full restore into a throw-away
# database), plus a .sha256 file and a dump of roles. The newest $BACKUP_KEEP
# backups are kept.
source "$(dirname "$(readlink -f "$0")")/../lib/common.sh"
load_env
require_docker

label=${1:-manual}
[[ $label =~ ^[A-Za-z0-9._-]{1,64}$ ]] || die "label must match [A-Za-z0-9._-]{1,64}"
db=${BACKUP_DB:-$PROD_DB}
valid_ident "$db"
container_running "$PG_CONTAINER" || die "database container '$PG_CONTAINER' is not running"

umask 077
install -d -m 0750 "$BACKUP_DIR"
ts=$(date -u +%Y%m%dT%H%M%SZ)
out="$BACKUP_DIR/${db}_${ts}_${label}.dump"
tmp="$out.partial"
scratch=""
cleanup() {
    rm -f "$tmp"
    [[ -n $scratch ]] && docker exec "$PG_CONTAINER" dropdb -U postgres --if-exists "$scratch" >/dev/null 2>&1 || true
}
trap cleanup EXIT

log "dumping database $db"
docker exec "$PG_CONTAINER" pg_dump -U postgres --format=custom --compress=6 --dbname="$db" > "$tmp"
[[ -s $tmp ]] || die "pg_dump produced an empty file"
docker exec -i "$PG_CONTAINER" pg_restore --list < "$tmp" > /dev/null \
    || die "dump is not readable by pg_restore"

if [[ ${BACKUP_VERIFY_RESTORE:-0} == 1 ]]; then
    scratch="restore_check_$$"
    docker exec "$PG_CONTAINER" createdb -U postgres "$scratch"
    docker exec -i "$PG_CONTAINER" pg_restore -U postgres --no-owner --no-privileges \
        --exit-on-error -d "$scratch" < "$tmp" > /dev/null || die "test restore failed"
    log "test restore into $scratch succeeded"
fi

mv "$tmp" "$out"
( cd "$BACKUP_DIR" && sha256sum "$(basename "$out")" > "$(basename "$out").sha256" )
docker exec "$PG_CONTAINER" pg_dumpall -U postgres --globals-only > "$BACKUP_DIR/globals_${ts}_${label}.sql"

# Retention: keep the newest $BACKUP_KEEP of each kind.
prune() { # $1 = glob prefix, $2 = suffix
    local f
    find "$BACKUP_DIR" -maxdepth 1 -name "$1*$2" -printf '%T@ %p\n' | sort -rn \
        | tail -n +"$((BACKUP_KEEP + 1))" | cut -d' ' -f2- \
        | while read -r f; do rm -f "$f" "$f.sha256"; done
}
prune "${db}_" ".dump"
prune "globals_" ".sql"

log "backup ok: $out ($(du -h "$out" | cut -f1))"
echo "$out"
