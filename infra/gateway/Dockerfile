# API gateway: Nginx reverse proxy, HTTPS termination, blue/green switching.
# Build:  docker build -t <registry>/gateway:<tag> infra/gateway
FROM nginx:stable-alpine

# Patch the base image on every build (keeps vulnerability scans green) and add
# openssl for the self-signed bootstrap certificate.
RUN apk upgrade --no-cache \
 && apk add --no-cache openssl \
 && rm -f /etc/nginx/conf.d/default.conf \
 && mkdir -p /etc/nginx/state /etc/nginx/snippets /etc/nginx/templates /var/www/certbot

# Ports the application containers listen on (override with -e if they differ).
ENV CERT_NAME=gateway \
    API_PORT=3001 \
    ADMIN_PORT=8199

COPY nginx.conf /etc/nginx/nginx.conf
COPY snippets/  /etc/nginx/snippets/
COPY templates/ /etc/nginx/templates/
COPY bin/gatewayctl /usr/local/bin/gatewayctl
COPY entrypoint.d/40-gateway-init.sh /docker-entrypoint.d/40-gateway-init.sh
# (chmod in a RUN instead of COPY --chmod: works with the legacy builder too)
RUN chmod 0755 /usr/local/bin/gatewayctl /docker-entrypoint.d/40-gateway-init.sh

EXPOSE 80 443

HEALTHCHECK --interval=15s --timeout=3s --start-period=5s --retries=3 \
  CMD wget -qO- http://127.0.0.1:8081/healthz >/dev/null || exit 1

LABEL org.opencontainers.image.title="api-gateway" \
      org.opencontainers.image.description="Nginx reverse proxy, HTTPS termination and blue/green switch"
