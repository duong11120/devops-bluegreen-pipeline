#!/usr/bin/env bash
# Host preparation (Ubuntu): Docker Engine + compose plugin, data directories,
# Docker log rotation, and cron jobs for cert renewal, nightly backup and cleanup.
# Idempotent: safe to run on every deployment.
source "$(dirname "$0")/../lib/common.sh"
require_root
load_env
export DEBIAN_FRONTEND=noninteractive

# ---- packages -----------------------------------------------------------------
# Ubuntu's own packages (docker.io + docker-compose-v2), the same ones the team's
# Ansible playbook used. Do NOT mix them with Docker Inc.'s docker-ce packages:
# they conflict and break apt.
need_pkgs=()
command -v curl >/dev/null   || need_pkgs+=(curl ca-certificates)
command -v cron >/dev/null   || need_pkgs+=(cron)
command -v docker >/dev/null || need_pkgs+=(docker.io)
docker compose version >/dev/null 2>&1 || need_pkgs+=(docker-compose-v2)
if ((${#need_pkgs[@]})); then
    if dpkg -s docker-ce >/dev/null 2>&1; then
        die "docker-ce from download.docker.com is installed; remove it or install its compose/buildx plugins manually"
    fi
    log "Installing packages: ${need_pkgs[*]}"
    apt-get update -q
    apt-get install -y -q "${need_pkgs[@]}"
fi
# BuildKit is nice to have, not required (the gateway Dockerfile builds without it).
docker buildx version >/dev/null 2>&1 || apt-get install -y -q docker-buildx >/dev/null 2>&1 \
    || warn "docker-buildx not available; using the legacy builder"


# ---- Docker daemon: log rotation (no full disk from container logs) + live-restore
# (containers keep running while dockerd restarts). Only written once.
if [[ ! -f /etc/docker/daemon.json ]]; then
    log "Configuring Docker log rotation"
    install -d /etc/docker
    cat > /etc/docker/daemon.json <<'EOF'
{
  "log-driver": "json-file",
  "log-opts": { "max-size": "10m", "max-file": "3" },
  "live-restore": true
}
EOF
    systemctl restart docker
fi
systemctl enable --now docker >/dev/null 2>&1 || true
systemctl enable --now cron   >/dev/null 2>&1 || true

if [[ -n ${DEPLOY_USER:-} ]] && id "$DEPLOY_USER" >/dev/null 2>&1; then
    if ! id -nG "$DEPLOY_USER" | grep -qw docker; then
        usermod -aG docker "$DEPLOY_USER"
        log "Added $DEPLOY_USER to the docker group (takes effect on next login)"
    fi
fi

# ---- persistent directories --------------------------------------------------
install -d -m 0755 "$DEVOPS_ROOT" "$DEVOPS_ROOT/gateway" "$DEVOPS_ROOT/gateway/state" \
                   "$DEVOPS_ROOT/letsencrypt" "$DEVOPS_ROOT/certbot-www"
install -d -m 0700 "$DEVOPS_ROOT/secrets"
install -d -m 0750 "$BACKUP_DIR"
chmod 600 "$INFRA_ENV"
if [[ -n ${DEPLOY_USER:-} ]] && id "$DEPLOY_USER" >/dev/null 2>&1; then
    # The deploy user runs devops-bg / devops-db-backup without sudo (it is in
    # the docker group, which is root-equivalent anyway).
    chown "$DEPLOY_USER" "$BACKUP_DIR" "$INFRA_ENV"
fi

# ---- convenience commands for the pipeline / operators -------------------------
for s in bg db-backup db-restore db-reset-test db-migrate; do
    ln -sfn "$INFRA_HOME/scripts/$s.sh" "/usr/local/bin/devops-$s"
done

# ---- cron ----------------------------------------------------------------------
cat > /etc/cron.d/devops-infra <<EOF
# Managed by $INFRA_HOME/setup/10-host.sh -- changes are overwritten.
SHELL=/bin/bash
PATH=/usr/local/sbin:/usr/local/bin:/usr/sbin:/usr/bin:/sbin:/bin

# Let's Encrypt renewal check, twice a day (renews only when < 30 days left)
17 3,15 * * * root $INFRA_HOME/scripts/cert-renew.sh >> /var/log/devops-cert-renew.log 2>&1

# Nightly production DB backup (pre-deployment backups are made by the pipeline)
5 2 * * * root $INFRA_HOME/scripts/db-backup.sh nightly >> /var/log/devops-db-backup.log 2>&1

# Keep the disk from filling up: images and build cache unused for 3 days.
# Images of running containers (prod + standby) are never removed.
40 4 * * * root docker image prune -af --filter "until=72h" >/dev/null 2>&1; docker builder prune -af --filter "until=72h" >/dev/null 2>&1
EOF
chmod 0644 /etc/cron.d/devops-infra

log "Host ready: $(docker --version)"
