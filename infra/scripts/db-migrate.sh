#!/usr/bin/env bash
# db-migrate.sh <database> <migrations-dir> [--dry-run]   (installed as `devops-db-migrate`)
#
# Minimal, dependency-free schema migrations for the external Postgres.
#   * migration files:  <dir>/NNN_description.sql   (e.g. 001_init.sql, 002_whitelist.sql)
#   * applied in name order, each in ONE transaction, as the database owner role
#     (so tables stay owned by block_prod / block_test, not by the superuser)
#   * bookkeeping in table  schema_migrations(version, checksum, applied_at)
#   * an already applied file that was edited afterwards is an ERROR -- write a new
#     migration instead of changing an old one
#
# Write expand-only migrations (add tables/columns; drop/rename only in a later
# release): during blue/green the PREVIOUS version keeps running against the
# migrated production database as the rollback target.
#
# Pipeline: run against blocklist_test first, then (after tests) against blocklist.
source "$(dirname "$(readlink -f "$0")")/../lib/common.sh"
load_env
require_docker

db=${1:-}; dir=${2:-}; dry=0
[[ ${3:-} == --dry-run ]] && dry=1
[[ -n $db && -d $dir ]] || die "usage: db-migrate.sh <database> <migrations-dir> [--dry-run]"
valid_ident "$db"
container_running "$PG_CONTAINER" || die "database container '$PG_CONTAINER' is not running"

q() { # $1 = SQL, prints result rows (tuples only)
    docker exec -i "$PG_CONTAINER" psql -U postgres -d "$db" -tAqX -v ON_ERROR_STOP=1 -c "$1"
}

owner=$(docker exec -i "$PG_CONTAINER" psql -U postgres -d postgres -tAqX \
        -c "SELECT pg_get_userbyid(datdba) FROM pg_database WHERE datname = '$db'")
[[ -n $owner ]] || die "database '$db' does not exist"
valid_ident "$owner"

q "SET ROLE $owner;
   CREATE TABLE IF NOT EXISTS schema_migrations (
       version    text PRIMARY KEY,
       checksum   text NOT NULL,
       applied_at timestamptz NOT NULL DEFAULT now());" >/dev/null

shopt -s nullglob
files=("$dir"/[0-9]*.sql)
((${#files[@]})) || { log "no migration files in $dir"; exit 0; }

applied=0
for f in "${files[@]}"; do
    v=$(basename "$f")
    [[ $v =~ ^[0-9]+_[A-Za-z0-9_.-]+\.sql$ ]] || die "bad migration file name: $v (expected NNN_name.sql)"
    sum=$(sha256sum "$f" | cut -d' ' -f1)
    have=$(q "SELECT checksum FROM schema_migrations WHERE version = '$v'")
    if [[ -n $have ]]; then
        [[ $have == "$sum" ]] || die "$v was changed after it was applied to $db -- add a new migration instead"
        continue
    fi
    if [[ $dry == 1 ]]; then
        log "[dry-run] would apply $v to $db"
        continue
    fi
    log "applying $v to $db (as $owner)"
    {
        echo "SET ROLE $owner;"
        cat "$f"
        echo
        echo "INSERT INTO schema_migrations (version, checksum) VALUES ('$v', '$sum');"
    } | docker exec -i "$PG_CONTAINER" psql -U postgres -d "$db" -1 -qX -v ON_ERROR_STOP=1 >/dev/null \
        || die "migration $v failed on $db -- rolled back, nothing changed"
    applied=$((applied + 1))
done

log "$db is up to date ($applied applied now, $(q 'SELECT count(*) FROM schema_migrations') total)"
