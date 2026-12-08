#!/usr/bin/env bash
# bg.sh (installed as `devops-bg`) -- host-side blue/green control for the
# pipeline and for operators. Routing changes are delegated to `gatewayctl` inside
# the gateway; this wrapper also deletes the containers of a colour that is no
# longer needed (compose project  ${APP_PROJECT_PREFIX}<colour>, e.g. app-green).
#
#   devops-bg status            routing state as JSON
#   devops-bg next              colour the next deployment must use (= not active)
#   devops-bg prepare           free that colour: drop any standby, delete leftover
#                               containers of it; prints the colour (for COLOR=$(...))
#   devops-bg stage <colour>    route pre. to <colour> once its containers are up
#   devops-bg switch            standby becomes prod; old prod stays as standby
#   devops-bg rollback          previous version back to prod; new one deleted
#   devops-bg discard           standby (old) version deleted, rollback no longer possible
#   devops-bg remove <colour>   delete containers of <colour> (refuses the active one)
#
# Order is always "route first, delete second", so production never points at a
# container that is being removed.
source "$(dirname "$(readlink -f "$0")")/../lib/common.sh"
load_env
require_docker
container_running "$GATEWAY_CONTAINER" || die "gateway container '$GATEWAY_CONTAINER' is not running"

gw() { docker exec "$GATEWAY_CONTAINER" gatewayctl "$@"; }
field() { sed -n "s/.*\"$1\":\"\([^\"]*\)\".*/\1/p"; }   # tiny JSON field reader
opposite() { [[ $1 == blue ]] && echo green || echo blue; }

remove_colour() {
    local c=$1 project active ids nets vols
    [[ $c == blue || $c == green ]] || die "invalid colour '$c'"
    active=$(gw status | field active)
    [[ $c != "$active" ]] || die "refusing to remove '$c': it is serving production"
    project="${APP_PROJECT_PREFIX}${c}"
    ids=$(docker ps -aq --filter "label=com.docker.compose.project=$project")
    if [[ -n $ids ]]; then
        # shellcheck disable=SC2086
        docker rm -f $ids >/dev/null
    fi
    nets=$(docker network ls -q --filter "label=com.docker.compose.project=$project")
    if [[ -n $nets ]]; then
        # shellcheck disable=SC2086
        docker network rm $nets >/dev/null || warn "could not remove networks of $project"
    fi
    # Per-colour volumes (e.g. log-data); persistent data lives in Postgres, not here.
    vols=$(docker volume ls -q --filter "label=com.docker.compose.project=$project")
    if [[ -n $vols ]]; then
        # shellcheck disable=SC2086
        docker volume rm $vols >/dev/null || warn "could not remove volumes of $project"
    fi
    log "removed $(wc -w <<<"$ids") container(s) of $project"
}

route_then_remove() { # $1 = gatewayctl command
    local out rm
    out=$(gw "$1")
    rm=$(field remove <<<"$out")
    [[ $rm == none ]] || remove_colour "$rm"
    echo "$out"
}

cmd=${1:-}
[[ $# -gt 0 ]] && shift
case "$cmd" in
    status)   gw status ;;
    next)     opposite "$(gw status | field active)" ;;
    prepare)
        route_then_remove discard >/dev/null
        next=$(opposite "$(gw status | field active)")
        remove_colour "$next"            # leftovers of a failed, never-staged deployment
        echo "$next" ;;
    stage)    [[ $# -eq 1 ]] || die "usage: devops-bg stage <blue|green>"; gw stage "$1" ;;
    switch)   gw switch ;;
    rollback) route_then_remove rollback ;;
    discard)  route_then_remove discard ;;
    remove)   [[ $# -eq 1 ]] || die "usage: devops-bg remove <blue|green>"; remove_colour "$1" ;;
    *)        sed -n '2,20p' "$(readlink -f "$0")" | sed 's/^# \{0,1\}//' >&2; exit 2 ;;
esac
