# Infrastructure & API Gateway (Role A)

Everything on the server that sits **outside** the blue/green application, plus
the Ansible playbooks the pipeline calls.

| Requirement (project spec)                                   | Where |
|--------------------------------------------------------------|-------|
| Nginx reverse proxy, HTTPS termination, HTTP→HTTPS redirect  | `infra/gateway/` |
| Let's Encrypt certificate for `prod.` **and** `pre.`         | `infra/setup/60-certs.sh`, cron renewal |
| Blue/green switching, `pre.` → 500 when there is no standby  | `infra/gateway/bin/gatewayctl`, `devops-bg` |
| IaC: environment, Postgres outside compose, cAdvisor, Prometheus | `infra/bootstrap.sh` + `infra/setup/*.sh`, `ansible/infra.yml` |
| DB backup before each deployment, DB migrations              | `devops-db-backup`, `devops-db-migrate` |
| Deploy / test / switch pipeline steps                        | `ansible/deploy.yml`, `ansible/switch.yml` |
| ROLLBACK / DISCARD OLD                                       | `ansible/rollback.yml`, `ansible/discard.yml` (admin panel: see below) |

Everything is idempotent: running it again converges to the same state.

---

## Architecture

As in the project diagram: the gateway talks only to the **admin panel** and the
**api-service**; log-service and blocklist-service sit behind them.

```
                    Internet   :80 (ACME + redirect)   :443 (TLS)
               ┌────────────────────▼──────────────────────┐
               │ gateway (Nginx) — the only published ports │  state on host:
               │  prod.<domain> → $active_color             │  /srv/devops/gateway/state
               │  pre.<domain>  → $standby_color, or 500    │
               └──────┬──────────────────────────┬──────────┘
        network "edge"│ /admin → admin-service   │ / → api-service
     ┌────────────────▼─────────┐   ┌────────────▼─────────────┐   ┌──────────┐
     │ app-blue                 │   │ app-green                │   │ cadvisor │
     │ blue-admin-service :8199 │   │ green-admin-service      │   └──────────┘
     │ blue-api-service   :3001 │   │ green-api-service        │   (edge, no ports)
     │ log-service        :5000 │   │ log-service              │
     │ blocklist-service  :5001 │   │ blocklist-service        │
     └──────────────┬───────────┘   └──────────────┬───────────┘
        network "db"│ (--internal: no internet)    │
               ┌────▼──────────────────────────────▼────┐
               │ postgres — own container, NOT in compose │  volume pgdata
               │ blocklist (prod) · blocklist_test (test) │
               └──────────────────────────────────────────┘
```

| Request                       | Goes to                                 |
|-------------------------------|-----------------------------------------|
| `/admin`, `/admin/…`          | `<colour>-admin-service:8199`, **prefix stripped** (`/admin/login` → `/login`) |
| everything else (`/`, `/x`…)  | `<colour>-api-service:3001`             |

For the admin panel the gateway also rewrites its redirects (`Location: /login`
→ `/admin/login`) and scopes its cookies to `/admin`. So the admin code keeps
using plain paths like `/login`; links in its HTML must be **relative**
(`login`, not `/login`) or start with `/admin/`.

---

## Pipeline flow (what the playbooks do)

```
deploy-green  ansible/deploy.yml -e image_tag=$IMAGE_TAG
  1  converge infra (bootstrap.sh --skip-certs)        – gateway, postgres, cAdvisor, Prometheus, cron
  2  devops-db-backup pre-deploy-<tag>                  – no backup → job fails, nothing deployed
  3  COLOR = devops-bg prepare                          – idle colour, leftovers deleted
  4  devops-db-reset-test --from-prod                   – blocklist_test = copy of production
     devops-db-migrate blocklist_test                   – new migrations tested on real data
  5  docker compose up app-<COLOR> (test DB), --wait    – all services healthy
  6  devops-bg stage <COLOR>                            – https://pre.<domain> → new version
test-green    curl https://pre.<domain>/ …              – new version, test DB, prod untouched
switch        ansible/switch.yml
  7  devops-db-backup pre-switch-<tag>
  8  devops-db-migrate blocklist                        – production schema (expand-only!)
  9  app-<COLOR> blocklist-service → production DB, smoke test pre.
 10  devops-bg switch                                   – prod. → new, previous = standby
```

Then in the admin panel: **DISCARD OLD** (standby deleted, `pre.` → 500) or
**ROLLBACK** (previous version back to prod, new one deleted, `pre.` → 500).

| State                    | prod.  | pre.   | ROLLBACK possible |
|--------------------------|--------|--------|-------------------|
| before deployment        | blue   | 500    | no                |
| after deploy-green       | blue   | green  | –                 |
| after switch             | green  | blue   | **yes**           |
| after DISCARD OLD        | green  | 500    | no                |
| after ROLLBACK (instead) | blue   | 500    | no                |

This matches the grading test cases A–C. Every response has an
`X-Deployment-Color` header, handy for demos: `curl -sI https://prod.<domain>`.

Switching is transactional: new config → `nginx -t` → graceful reload → wait
until the new config is really serving. Any failure restores the previous files
and exits non-zero. No connections are dropped.

---

## First-time setup

1. **CSC security group**: inbound TCP **22, 80, 443** (the spec's "442/24" are
   typos). Port 80 is needed for Let's Encrypt and the HTTP→HTTPS redirect.
2. Send the VM's public IP to course staff; wait until `dig +short prod.<domain>`
   and `pre.<domain>` return it.
3. Add the **masked CI/CD variables** (Settings → CI/CD → Variables):

   | Variable | Value |
   |----------|-------|
   | `DOMAIN_BASE` | `xyz.treok.eu` (our team's sub-domain) |
   | `LE_EMAIL` | team e-mail for certificate notices |
   | `PG_SUPERUSER_PASSWORD`, `BLOCK_DB_PASSWORD`, `BLOCK_TEST_DB_PASSWORD` | `openssl rand -hex 24` each (alphanumeric only) |
   | `ADMIN_USERNAME`, `ADMIN_PASSWORD_HASH` | admin login; hash made with argon2 (as in adminService.js) |
   | `ADMIN_SESSION_SECRET` | `openssl rand -hex 32` — **same for both colours** |
   | `BLOCK_API_KEY` | `openssl rand -hex 24` |
   | `PRE_HOST` | `pre.xyz.treok.eu` (used by test-green) |
   | `DEPLOY_SSH_KEY`, `VM_HOST`, `VM_USER` | as before |

4. Run the infra playbook once (from a machine with Ansible, or as a manual CI
   job), first with `LE_STAGING=1`, then with `LE_STAGING=0` and `LE_FORCE=1`:
   ```bash
   ansible-playbook -i "$VM_HOST," -u "$VM_USER" ansible/infra.yml
   ```
   Until a certificate exists the gateway uses a self-signed one, so it can start
   before DNS is ready. Renewal then runs from cron twice a day.

Without Ansible (directly on the VM): copy `infra/infra.env.example` to
`/srv/devops/infra.env` (mode 600), fill it in, run `sudo infra/bootstrap.sh`.

---

## Notes for the other roles

**Pipeline**
- CI already calls `ansible/deploy.yml` and `ansible/switch.yml`; no change is
  needed in those jobs. Images must be pushed as `<registry>/<service>:<tag>`
  with the service folder names (`log-service`, `api-service`,
  `blocklist-service`, `admin-service`) — this is what the old
  `docker-compose.yml.j2` got wrong (`logservice`), now replaced by
  `ansible/templates/app-compose.yml.j2`.
- Add `admin-service` (PORT 8199) to the `.services` matrix once it is merged.
  `deploy.yml` deploys the admin panel automatically when `admin-service/Dockerfile`
  exists in the branch.
- Prometheus is installed by `infra/setup/45-prometheus.sh` during that same
  bootstrap. It scrapes cAdvisor, stores data in a persistent Docker volume, and
  is available to the admin service as `http://prometheus:9090` on the `edge`
  network. It does not publish a host port.
- Suggested clean-up job, so a failed new version never lingers on `pre.`:
  ```yaml
  abort:                       # stages: … deploy-green, test-green, abort, switch
    extends: .ansible_job
    stage: abort
    when: on_failure
    script:
      - ansible-playbook -i "$VM_HOST," -u "$VM_USER" --private-key ~/.ssh/id_ed25519 ansible/discard.yml
  ```
- `ansible/clean.yml` belongs to the old exercise-3 layout. `deploy.yml` stops
  that old stack once (its DB volume is kept, its compose file renamed).

**blocklist-service**
- The database is external now: host `postgres`, database/user/password from env
  (`DB_NAME` is `blocklist_test` while testing, `blocklist` after the switch).
- Schema changes go in `blocklist-service/migrations/NNN_name.sql` (`001_init.sql`
  replaces `init.sql`). Never edit an applied file; add `002_whitelist.sql` etc.
  Migrations must be **expand-only** (add tables/columns): the previous version
  keeps running on the migrated production DB as the rollback target.
- `BLOCK_API_KEY` is passed to blocklist-, api- and admin-service.

**api-service**
- Its `get_client_ip()` (first `X-Forwarded-For` entry) keeps working: the
  gateway **overwrites** `X-Forwarded-For` with the real client IP, so clients
  can't spoof it to dodge the blocklist.
- `/health` is used by the deploy smoke tests.

**admin panel**
- Runs behind TLS termination: add `app.set('trust proxy', 1)`, otherwise
  express-session will not send the `secure` cookie in production.
- Use `process.env.SESSION_SECRET` (passed in) instead of `'temporary-secret'`,
  so a login stays valid after a switch.
- Logout clears `connect.sid`, but the cookie is named `admin.sid`.
- A `/health` route would make the healthcheck nicer (a TCP check is used now).
- It gets `/var/run/docker.sock` and these env vars: `DEPLOYMENT_COLOR`,
  `PROMETHEUS_URL`, `CADVISOR_URL`, `BLOCKLIST_SERVICE_URL`, `LOG_SERVICE_URL`,
  `GATEWAY_CONTAINER`.
- **ROLLBACK / DISCARD OLD** = run `gatewayctl` in the gateway, then delete the
  containers of the colour named in `"remove"`:
  ```js
  // npm install dockerode
  const Docker = require('dockerode'); const docker = new Docker();
  async function gatewayctl(cmd) {           // 'status' | 'rollback' | 'discard'
    const exec = await docker.getContainer('gateway').exec(
      { Cmd: ['gatewayctl', cmd], AttachStdout: true, AttachStderr: true });
    const stream = await exec.start({});
    const out = []; docker.modem.demuxStream(stream, { write: c => out.push(c) }, { write: () => {} });
    await new Promise(r => stream.on('end', r));
    const { ExitCode } = await exec.inspect();
    if (ExitCode !== 0) throw new Error(`gatewayctl ${cmd} failed`);
    return JSON.parse(Buffer.concat(out).toString());  // {active, standby, updated, remove}
  }
  async function removeColour(colour) {      // call AFTER sending the HTTP response
    const list = await docker.listContainers({ all: true,
      filters: { label: [`com.docker.compose.project=app-${colour}`] } });
    const self = process.env.HOSTNAME;       // own container id prefix
    list.sort((a, b) => a.Id.startsWith(self) - b.Id.startsWith(self));   // self last
    for (const c of list) await docker.getContainer(c.Id).remove({ force: true });
  }
  ```
  **ROLLBACK deletes the colour the admin panel itself runs in**, so: answer the
  request first, then delete in the background, own container last. Enable the
  buttons only while `standby !== 'none'`. Show `active`/`standby` colours and
  versions (container label `devops.version`).
- Container metrics are queried by the admin service from Prometheus at
  `http://prometheus:9090`; Prometheus scrapes cAdvisor using
  `infra/prometheus.yml`. cAdvisor's direct endpoints are also available at
  `http://cadvisor:8080/api/v2.0/stats?type=docker&recursive=true` and
  `/api/v2.0/spec?type=docker&recursive=true` (start time, labels, image).

---

## Commands on the server

| Command | Does |
|---------|------|
| `devops-bg status` | routing state (JSON) |
| `devops-bg prepare / stage <c> / switch / rollback / discard` | blue/green steps (see above) |
| `devops-db-backup <label>` | verified backup of `blocklist`, prints the file path |
| `devops-db-restore <file> --yes` | restore (safety backup first, single transaction) |
| `devops-db-reset-test [--from-prod]` | recreate `blocklist_test` |
| `devops-db-migrate <db> <dir> [--dry-run]` | apply new migrations |
| `docker exec gateway gatewayctl history` | when was what switched |

Paths: settings/secrets `/srv/devops/infra.env` (600), routing state
`/srv/devops/gateway/state/`, backups `/srv/devops/backups/` (newest 20 kept,
also nightly at 02:05 UTC), certificates `/srv/devops/letsencrypt/`, app
compose files `/opt/devops-app/<colour>/`.

## Security notes

- Only the gateway publishes ports. cAdvisor, Prometheus, Postgres and
  blocklist-service are internal; the `db` network has no internet access.
- Secrets only in masked CI variables and `infra.env` (600); the Postgres
  superuser password is mounted as a file, not visible in `docker inspect`. The
  test DB role cannot connect to production and vice versa.
- TLS 1.2/1.3, HSTS **without** `includeSubDomains` (treok.eu is shared by all
  teams), `nosniff`, `X-Frame-Options: DENY`, server version hidden; unknown host
  names on 443 get the connection closed.
- Gateway image: `nginx:stable-alpine` + `apk upgrade` at build. Postgres follows
  the latest 17.x (`PG_UPGRADE=1 infra/bootstrap.sh 30-postgres`).
- The admin panel's Docker socket is root-equivalent access to the host — worth
  a sentence in the report.

## Troubleshooting

| Symptom | Check |
|---------|-------|
| 502 on prod./pre. | that colour's containers missing or not healthy: `docker ps --filter label=devops.color` |
| certificate warning | still the bootstrap cert → `ansible/infra.yml`; staging cert → `LE_FORCE=1` |
| certbot fails | `dig +short prod.<domain>`, port 80 open in the CSC security group |
| deploy fails at backup | Postgres down? `docker logs postgres` |
| migration refused | an applied migration file was edited — revert it, add a new one |
| stuck lock | `docker exec gateway rmdir /etc/nginx/state/.lock` |

## Tested

Gateway config and `gatewayctl` end to end with real Nginx and fake blue/green
services: test cases A, B, C, redirect, ACME, `/admin` prefix stripping, cookie
scoping and redirect rewriting, spoofed `X-Forwarded-For`, refused operations,
automatic rollback of a broken config, state surviving a restart. Backups,
restore, test-DB reset, migrations and role isolation against real PostgreSQL.
Playbooks pass `ansible-playbook --syntax-check` and `ansible-lint`; the compose
template renders to a valid file (`docker compose config`). Not yet run: the
playbooks against the real VM.
