#!/usr/bin/env bash
# Renew the Let's Encrypt certificate if it expires within 30 days, then make the
# gateway pick it up (graceful reload). Run by cron twice a day.
source "$(dirname "$0")/../lib/common.sh"
load_env
require_docker

docker run --rm \
    -v "$DEVOPS_ROOT/letsencrypt:/etc/letsencrypt" \
    -v "$DEVOPS_ROOT/certbot-www:/var/www/certbot" \
    "$CERTBOT_IMAGE" renew --webroot -w /var/www/certbot --non-interactive --quiet

# Cheap and harmless when nothing changed.
docker exec "$GATEWAY_CONTAINER" gatewayctl ssl-refresh >/dev/null
log "renewal check done"
