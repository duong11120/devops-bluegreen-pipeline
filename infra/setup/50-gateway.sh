#!/usr/bin/env bash
# API gateway container (Nginx): the only container with published ports (80, 443).
#
# GATEWAY_IMAGE  image built by the pipeline (e.g. registry/.../gateway:<sha>);
#                empty -> build locally from $INFRA_HOME/gateway.
#
# The new image is validated with `nginx -t` (same env + mounts) BEFORE the running
# gateway is replaced, so a broken config never reaches production. Replacement
# happens only when the image or settings actually changed (~1 s interruption);
# routing state and certificates live on the host and survive it.
source "$(dirname "$0")/../lib/common.sh"
require_root
load_env
require_docker
require_vars DOMAIN_BASE
[[ $DOMAIN_BASE =~ ^[a-z0-9.-]+$ ]] || die "DOMAIN_BASE looks wrong: '$DOMAIN_BASE'"

if [[ -n ${GATEWAY_IMAGE:-} ]]; then
    docker pull -q "$GATEWAY_IMAGE" >/dev/null || image_id "$GATEWAY_IMAGE" >/dev/null \
        || die "cannot pull $GATEWAY_IMAGE (docker login to the registry first?)"
    img=$GATEWAY_IMAGE
else
    img=devops/gateway:local
    log "GATEWAY_IMAGE not set -- building $img from $INFRA_HOME/gateway"
    docker build --pull -q -t "$img" "$INFRA_HOME/gateway" >/dev/null
fi

run_args=(
    --network "$NET_EDGE"
    -e "DOMAIN_BASE=$DOMAIN_BASE"
    -e "CERT_NAME=$CERT_NAME"
    -e "API_PORT=$API_PORT"
    -e "ADMIN_PORT=$ADMIN_PORT"
    -v "$DEVOPS_ROOT/gateway/state:/etc/nginx/state"
    -v "$DEVOPS_ROOT/letsencrypt:/etc/letsencrypt:ro"
    -v "$DEVOPS_ROOT/certbot-www:/var/www/certbot:ro"
)

# Fingerprint of everything that defines the container; unchanged -> keep it running.
want_hash=$(printf '%s\n' "$(image_id "$img")" "${run_args[@]}" | sha256sum | cut -c1-16)

if container_exists "$GATEWAY_CONTAINER" \
   && [[ $(container_label "$GATEWAY_CONTAINER" devops.config-hash) == "$want_hash" ]]; then
    container_running "$GATEWAY_CONTAINER" || docker start "$GATEWAY_CONTAINER" >/dev/null
    wait_healthy "$GATEWAY_CONTAINER" 30
    log "gateway up to date ($img)"
    exit 0
fi

log "Validating gateway configuration (nginx -t) with $img"
if ! out=$(docker run --rm "${run_args[@]}" "$img" nginx -t 2>&1); then
    printf '%s\n' "$out" >&2
    die "new gateway configuration is invalid -- running gateway left untouched"
fi

log "Replacing gateway container"
docker rm -f "$GATEWAY_CONTAINER" >/dev/null 2>&1 || true
docker run -d --name "$GATEWAY_CONTAINER" \
    --restart unless-stopped \
    -p 80:80 -p 443:443 \
    --memory 128m \
    --label devops.role=gateway \
    --label "devops.config-hash=$want_hash" \
    "${run_args[@]}" \
    "$img" >/dev/null

wait_healthy "$GATEWAY_CONTAINER" 30
log "gateway running: $(docker exec "$GATEWAY_CONTAINER" gatewayctl status)"
