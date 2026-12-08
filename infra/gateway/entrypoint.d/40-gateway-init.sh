#!/bin/sh
# Runs from the official nginx image entrypoint, after 20-envsubst-on-templates.sh.
set -eu

if [ -z "${DOMAIN_BASE:-}" ]; then
    echo "40-gateway-init: DOMAIN_BASE is not set (e.g. DOMAIN_BASE=xyz.treok.eu)" >&2
    exit 1
fi

/usr/local/bin/gatewayctl init >/dev/null
