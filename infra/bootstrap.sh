#!/usr/bin/env bash
# One command to set up (or re-converge) the whole server. Idempotent -- the
# pipeline can run it on every deployment.
#
#   sudo ./bootstrap.sh                 everything
#   sudo ./bootstrap.sh --skip-certs    everything except Let's Encrypt
#   sudo ./bootstrap.sh 30-postgres     just the named step(s)
#
# Settings and secrets come from /srv/devops/infra.env (see infra.env.example).
SRC=$(cd "$(dirname "$0")" && pwd)
source "$SRC/lib/common.sh"
require_root
load_env

skip_certs=0
only=()
for a in "$@"; do
    case "$a" in
        --skip-certs) skip_certs=1 ;;
        -h|--help) sed -n '2,10p' "$0"; exit 0 ;;
        *) only+=("$a") ;;
    esac
done

[[ -f $INFRA_ENV ]] || die "missing $INFRA_ENV -- copy infra.env.example there and fill it in (chmod 600)"

# Install a copy at a stable path, used by cron jobs and the devops-* commands.
if [[ $SRC != "$INFRA_HOME" ]]; then
    install -d "$(dirname "$INFRA_HOME")"
    rm -rf "$INFRA_HOME.new"
    cp -a "$SRC" "$INFRA_HOME.new"
    rm -rf "$INFRA_HOME"
    mv "$INFRA_HOME.new" "$INFRA_HOME"
    chmod +x "$INFRA_HOME"/setup/*.sh "$INFRA_HOME"/scripts/*.sh "$INFRA_HOME"/bootstrap.sh
    log "installed infra scripts to $INFRA_HOME"
fi

for step in "$INFRA_HOME"/setup/[0-9][0-9]-*.sh; do
    name=$(basename "$step" .sh)
    if ((${#only[@]})); then
        [[ " ${only[*]} " == *" $name "* ]] || continue
    fi
    [[ $skip_certs == 1 && $name == 60-certs ]] && continue
    log "==> $name"
    bash "$step"
done

log "bootstrap complete"
