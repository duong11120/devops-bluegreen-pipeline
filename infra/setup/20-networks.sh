#!/usr/bin/env bash
# Shared Docker networks (created once, outside any compose project so that blue
# and green deployments can come and go):
#   edge  gateway <-> gateway-facing app containers, cAdvisor
#   db    postgres <-> blocklist-service.  --internal: no route to the internet.
source "$(dirname "$0")/../lib/common.sh"
load_env
require_docker

ensure_network() { # $1 name, $2 internal(true|false)
    local name=$1 internal=$2 current
    if current=$(docker network inspect -f '{{.Internal}}' "$name" 2>/dev/null); then
        [[ $current == "$internal" ]] || warn "network $name exists with internal=$current (wanted $internal); leaving it"
        log "network $name: exists"
    else
        if [[ $internal == true ]]; then
            docker network create --driver bridge --internal "$name" >/dev/null
        else
            docker network create --driver bridge "$name" >/dev/null
        fi
        log "network $name: created (internal=$internal)"
    fi
}

ensure_network "$NET_EDGE" false
ensure_network "$NET_DB" true
