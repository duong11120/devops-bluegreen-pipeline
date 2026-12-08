#!/usr/bin/env bash
# Let's Encrypt certificate covering  prod.$DOMAIN_BASE  and  pre.$DOMAIN_BASE
# (one certificate, two names), obtained with certbot's webroot method through the
# running gateway. Idempotent: does nothing while the certificate is valid for
# more than 30 days. Renewal runs from cron (scripts/cert-renew.sh).
#
# Requirements: both DNS names point to this VM, port 80 is open in the CSC
# security group. Set LE_STAGING=1 while experimenting (Let's Encrypt rate limits:
# 5 duplicate certificates per week); switching from staging to production then
# needs LE_FORCE=1 once.
source "$(dirname "$0")/../lib/common.sh"
require_root
load_env
require_docker
require_vars DOMAIN_BASE LE_EMAIL
container_running "$GATEWAY_CONTAINER" || die "gateway is not running (run setup/50-gateway.sh first)"

domains=("prod.$DOMAIN_BASE" "pre.$DOMAIN_BASE")
webroot="$DEVOPS_ROOT/certbot-www"

# ---- preflight: can Let's Encrypt reach us over HTTP? -------------------------
token="preflight-$(head -c 8 /dev/urandom | od -An -tx1 | tr -d ' \n')"
install -d -m 0755 "$webroot/.well-known/acme-challenge"
echo "$token" > "$webroot/.well-known/acme-challenge/$token"
chmod 0644 "$webroot/.well-known/acme-challenge/$token"
for d in "${domains[@]}"; do
    if got=$(curl -fsS --max-time 10 "http://$d/.well-known/acme-challenge/$token" 2>&1) && [[ $got == "$token" ]]; then
        log "preflight ok: http://$d reaches this gateway"
    else
        warn "preflight failed for $d ($got) -- check DNS (dig +short $d) and that port 80 is open"
    fi
done
rm -f "$webroot/.well-known/acme-challenge/$token"

# ---- certbot ----------------------------------------------------------------------
args=(certonly --webroot -w /var/www/certbot
      --cert-name "$CERT_NAME"
      --email "$LE_EMAIL" --agree-tos --no-eff-email --non-interactive
      --keep-until-expiring)
for d in "${domains[@]}"; do args+=(-d "$d"); done
[[ ${LE_STAGING:-0} == 1 ]] && args+=(--staging)
[[ ${LE_FORCE:-0} == 1 ]] && args+=(--force-renewal)

log "Requesting/validating certificate for ${domains[*]}"
docker run --rm \
    -v "$DEVOPS_ROOT/letsencrypt:/etc/letsencrypt" \
    -v "$webroot:/var/www/certbot" \
    "$CERTBOT_IMAGE" "${args[@]}"

docker exec "$GATEWAY_CONTAINER" gatewayctl ssl-refresh >/dev/null
log "certificate installed: $(docker exec "$GATEWAY_CONTAINER" openssl x509 -noout -subject -enddate \
      -in "/etc/letsencrypt/live/$CERT_NAME/fullchain.pem" | tr '\n' ' ')"
