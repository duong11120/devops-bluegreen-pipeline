#!/usr/bin/env bash
# cAdvisor: per-container CPU, memory, network, uptime metrics for the admin panel.
# Not published on any host port (cAdvisor has no authentication); the admin panel
# reads it over the "edge" network at  http://cadvisor:8080/api/v2.0/...
# Check https://github.com/google/cadvisor/releases and override CADVISOR_IMAGE
# in infra.env to upgrade.
source "$(dirname "$0")/../lib/common.sh"
require_root
load_env
require_docker

docker pull -q "$CADVISOR_IMAGE" >/dev/null || warn "could not pull $CADVISOR_IMAGE, using local copy"

if container_exists "$CADVISOR_CONTAINER" \
   && [[ $(container_image_id "$CADVISOR_CONTAINER") == "$(image_id "$CADVISOR_IMAGE")" ]]; then
    container_running "$CADVISOR_CONTAINER" || docker start "$CADVISOR_CONTAINER" >/dev/null
    log "cAdvisor up to date ($CADVISOR_IMAGE)"
    exit 0
fi

docker rm -f "$CADVISOR_CONTAINER" >/dev/null 2>&1 || true
docker run -d --name "$CADVISOR_CONTAINER" \
    --restart unless-stopped \
    --network "$NET_EDGE" \
    --privileged --device /dev/kmsg \
    --memory 256m --cpus 0.5 \
    -v /:/rootfs:ro \
    -v /var/run:/var/run:ro \
    -v /sys:/sys:ro \
    -v /var/lib/docker/:/var/lib/docker:ro \
    -v /dev/disk/:/dev/disk:ro \
    --label devops.role=monitoring \
    "$CADVISOR_IMAGE" \
    --docker_only=true \
    --housekeeping_interval=10s \
    --store_container_labels=true \
    --disable_metrics=percpu,sched,tcp,udp,hugetlb,referenced_memory,cpu_topology,resctrl,advtcp,process \
    >/dev/null

wait_healthy "$CADVISOR_CONTAINER" 120   # its healthcheck runs every 30 s
log "cAdvisor running ($CADVISOR_IMAGE) at http://$CADVISOR_CONTAINER:8080 on network '$NET_EDGE'"
