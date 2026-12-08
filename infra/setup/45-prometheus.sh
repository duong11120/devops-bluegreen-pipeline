#!/usr/bin/env bash
# Prometheus scrapes cAdvisor and provides container metrics to the admin panel.
source "$(dirname "$0")/../lib/common.sh"
require_root
load_env
require_docker

config="$INFRA_HOME/prometheus.yml"
[[ -r $config ]] || die "missing Prometheus config: $config"

docker pull -q "$PROMETHEUS_IMAGE" >/dev/null || warn "could not pull $PROMETHEUS_IMAGE, using local copy"
docker run --rm --entrypoint /bin/promtool \
    -v "$config:/etc/prometheus/prometheus.yml:ro" \
    "$PROMETHEUS_IMAGE" check config /etc/prometheus/prometheus.yml

docker volume create "$PROMETHEUS_VOLUME" >/dev/null
config_hash=$(sha256sum "$config" | cut -c1-16)
want_hash=$(printf '%s\n' "$(image_id "$PROMETHEUS_IMAGE")" "$config_hash" "$PROMETHEUS_VOLUME" "healthcheck-v1" | sha256sum | cut -c1-16)
if container_exists "$PROMETHEUS_CONTAINER" \
   && [[ $(container_label "$PROMETHEUS_CONTAINER" devops.config-hash) == "$want_hash" ]]; then
    container_running "$PROMETHEUS_CONTAINER" || docker start "$PROMETHEUS_CONTAINER" >/dev/null
    log "Prometheus up to date ($PROMETHEUS_IMAGE)"
    exit 0
fi

docker rm -f "$PROMETHEUS_CONTAINER" >/dev/null 2>&1 || true
docker run -d --name "$PROMETHEUS_CONTAINER" \
    --restart unless-stopped \
    --network "$NET_EDGE" \
    --memory 256m --cpus 0.5 \
    --label devops.role=monitoring \
    --label "devops.config-hash=$want_hash" \
    --health-cmd "wget -qO /dev/null http://127.0.0.1:9090/-/healthy || exit 1" \
    --health-interval 10s --health-timeout 5s --health-retries 6 --health-start-period 20s \
    -v "$config:/etc/prometheus/prometheus.yml:ro" \
    -v "$PROMETHEUS_VOLUME:/prometheus" \
    "$PROMETHEUS_IMAGE" \
    --config.file=/etc/prometheus/prometheus.yml \
    --storage.tsdb.path=/prometheus \
    --storage.tsdb.retention.time=15d \
    >/dev/null

wait_healthy "$PROMETHEUS_CONTAINER" 90
log "Prometheus running at http://$PROMETHEUS_CONTAINER:9090 on network '$NET_EDGE'"
