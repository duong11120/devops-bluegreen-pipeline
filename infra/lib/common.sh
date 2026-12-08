#!/usr/bin/env bash
# Shared helpers for the infra scripts. Source it, don't execute it.
# shellcheck disable=SC2034  # variables here are used by the sourcing scripts
set -Eeuo pipefail

# ---- locations (override via environment or infra.env) ----------------------
DEVOPS_ROOT=${DEVOPS_ROOT:-/srv/devops}          # persistent data on the server
INFRA_HOME=${INFRA_HOME:-/opt/devops/infra}      # installed copy of these scripts
INFRA_ENV=${INFRA_ENV:-$DEVOPS_ROOT/infra.env}   # secrets + settings (chmod 600)

log()  { printf '[%s] %s\n' "$(date -u +%H:%M:%SZ)" "$*" >&2; }
warn() { log "WARN: $*"; }
die()  { log "ERROR: $*"; exit 1; }

require_root() { [[ $EUID -eq 0 ]] || die "run as root (sudo $0)"; }

# Variables that may be given on the command line for a single run
# (e.g. `sudo GATEWAY_IMAGE=... bootstrap.sh`) and then win over infra.env.
OVERRIDABLE_VARS=(GATEWAY_IMAGE PG_IMAGE CADVISOR_IMAGE PROMETHEUS_IMAGE PG_UPGRADE LE_STAGING LE_FORCE
                  BACKUP_DB BACKUP_VERIFY_RESTORE BACKUP_KEEP)

load_env() {
    local v mode
    local -A override=()
    for v in "${OVERRIDABLE_VARS[@]}"; do
        [[ -n ${!v:-} ]] && override[$v]=${!v}
    done
    if [[ -f $INFRA_ENV && -r $INFRA_ENV ]]; then
        mode=$(stat -c %a "$INFRA_ENV")
        [[ $mode == 600 || $mode == 400 ]] || warn "$INFRA_ENV has mode $mode, expected 600"
        set -a
        # shellcheck disable=SC1090
        source "$INFRA_ENV"
        set +a
    elif [[ -f $INFRA_ENV ]]; then
        warn "$INFRA_ENV is not readable by $(id -un) -- using defaults"
    fi
    for v in "${!override[@]}"; do printf -v "$v" '%s' "${override[$v]}"; done
    apply_defaults
}

apply_defaults() {
    NET_EDGE=${NET_EDGE:-edge}
    NET_DB=${NET_DB:-db}
    PG_CONTAINER=${PG_CONTAINER:-postgres}
    PG_IMAGE=${PG_IMAGE:-postgres:17-alpine}
    PG_VOLUME=${PG_VOLUME:-pgdata}
    PROD_DB=${PROD_DB:-blocklist}
    PROD_DB_USER=${PROD_DB_USER:-block_prod}
    TEST_DB=${TEST_DB:-blocklist_test}
    TEST_DB_USER=${TEST_DB_USER:-block_test}
    GATEWAY_CONTAINER=${GATEWAY_CONTAINER:-gateway}
    CADVISOR_CONTAINER=${CADVISOR_CONTAINER:-cadvisor}
    CADVISOR_IMAGE=${CADVISOR_IMAGE:-gcr.io/cadvisor/cadvisor:v0.55.1}
    PROMETHEUS_CONTAINER=${PROMETHEUS_CONTAINER:-prometheus}
    PROMETHEUS_IMAGE=${PROMETHEUS_IMAGE:-prom/prometheus:v3.10.0}
    PROMETHEUS_VOLUME=${PROMETHEUS_VOLUME:-prometheus_data}
    CERTBOT_IMAGE=${CERTBOT_IMAGE:-certbot/certbot:latest}
    CERT_NAME=${CERT_NAME:-gateway}
    BACKUP_DIR=${BACKUP_DIR:-$DEVOPS_ROOT/backups}
    BACKUP_KEEP=${BACKUP_KEEP:-20}
    APP_PROJECT_PREFIX=${APP_PROJECT_PREFIX:-app-}
    API_PORT=${API_PORT:-3001}
    ADMIN_PORT=${ADMIN_PORT:-8199}
}

require_vars() {
    local v
    for v in "$@"; do
        [[ -n ${!v:-} ]] || die "required variable $v is not set (see infra.env.example)"
    done
}

require_docker() {
    command -v docker >/dev/null || die "docker is not installed (run setup/10-host.sh)"
    docker info >/dev/null 2>&1 || die "cannot talk to the docker daemon"
}

container_exists()  { docker container inspect "$1" >/dev/null 2>&1; }
container_running() { [[ $(docker container inspect -f '{{.State.Running}}' "$1" 2>/dev/null) == true ]]; }
container_image_id() { docker container inspect -f '{{.Image}}' "$1" 2>/dev/null; }
image_id() { docker image inspect -f '{{.Id}}' "$1" 2>/dev/null; }
container_label() { docker container inspect -f "{{ index .Config.Labels \"$2\" }}" "$1" 2>/dev/null; }

# Wait until a container's Docker health status is "healthy" (or no healthcheck + running).
wait_healthy() { # $1 container, $2 timeout seconds
    local c=$1 t=${2:-60} s
    for ((i = 0; i < t; i++)); do
        s=$(docker container inspect -f '{{if .State.Health}}{{.State.Health.Status}}{{else}}{{.State.Status}}{{end}}' "$c" 2>/dev/null || echo missing)
        [[ $s == healthy ]] && return 0
        [[ $s == exited || $s == dead || $s == missing ]] && break
        sleep 1
    done
    docker logs --tail 30 "$c" >&2 2>&1 || true
    die "container $c did not become healthy (status: $s)"
}

# Run SQL from stdin as the Postgres superuser inside the DB container.
psql_admin() { # $1 = database (default postgres)
    docker exec -i "$PG_CONTAINER" psql -U postgres -d "${1:-postgres}" -v ON_ERROR_STOP=1 -q -X
}

valid_ident() { [[ $1 =~ ^[a-z_][a-z0-9_]{0,62}$ ]] || die "invalid SQL identifier: '$1'"; }
valid_secret() { # passwords are interpolated into SQL/psql scripts -> keep them alphanumeric
    [[ ${!1} =~ ^[A-Za-z0-9]{16,128}$ ]] || die "$1 must be 16-128 alphanumeric chars (generate: openssl rand -hex 24)"
}
