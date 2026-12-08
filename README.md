# group149 – COMP-SE-140 DevOps final project

An IP blocklist service delivered by a GitLab CI/CD pipeline with blue/green deployments to a cPouta VM.

- **Production:** https://prod.group149.treok.eu
- **Standby / new version under test:** https://pre.group149.treok.eu
- **Admin panel:** https://prod.group149.treok.eu/admin (login required; credentials are provided separately)

## Team

| Member | Role |
|---|---|
| Niklas Kasakkamäki| A – Infrastructure, Ansible, blue/green gateway |
| Duong Dao | B – CI/CD pipeline |
| Juho Kettunen | C – Admin panel, monitoring |
| Iina Parikainen | D – Backend services |

## Architecture

```
Users ──HTTPS──> Nginx gateway ──> prod. → active colour (blue or green)
                                └─> pre.  → standby colour (new version under test / previous version)

Each colour: api-service · log-service · blocklist-service · admin-service
Shared:      Postgres 17 (blocklist = production, blocklist_test = test copy)
Monitoring:  cAdvisor + Prometheus
```

| Service | Purpose |
|---|---|
| api-service | Public entry point. `/` returns the release history unless the client IP is blocked; unknown paths are recorded in the blocklist |
| log-service | Serves `release_history.md` |
| blocklist-service | Blocklist, whitelist and blocked IPs (Postgres), protected with an API key |
| admin-service | Admin panel: container status (CPU, memory, uptime from Prometheus/cAdvisor), block/whitelist IPs, ROLLBACK and DISCARD OLD |

## Workflow

1. Create a branch from `main`: `<role>/<task>` (e.g. `backend/whitelist`).
2. Commit and push; the branch pipeline builds, tests and scans.
3. Open a merge request to `main` with `Closes #<issue>`. It needs a green pipeline and a review from another team member.
4. Merging to `main` deploys automatically (blue/green). `main` is protected: no direct pushes.

Work is tracked on the GitLab issue board (labels: infra, pipeline, backend, admin-panel, docs) and time is logged with `/spend`.

## CI/CD pipeline

```
every pipeline:  build → test (smoke) → scan
main only:       deliver → deploy-green → test-green → switch
on failure:      discard-failed-green
manual:          infra-setup, vm-ssh-check
```

- Unit tests run inside each service's Dockerfile, so an image that fails its tests cannot be built.
- Images are tagged with the commit SHA.
- A new version is first started in the idle colour against a copy of the production database and tested through `pre.`; only then is `prod.` switched.
- Details: Wiki page **CI CD pipeline**.

## Rules for every service

- Has a `Dockerfile` with a test stage (unit tests during build).
- Answers `GET /health` with 200 `{"status":"ok"}` (used by the smoke test and the deployment checks).
- Reads its port from the `PORT` environment variable.
- Database changes are added as `blocklist-service/migrations/00N_*.sql` and must be **add-only** (no drops or renames), so rollback stays safe.

## Secrets

Never commit secrets. All passwords, keys and the admin password hash are GitLab CI/CD variables (Protected, Masked) and are passed to the containers by the deployment.

## Documentation

- Wiki: **CI CD pipeline**, **DORA metrics**, **Working Hours**, and the pages for the admin panel and backend services
- `LLM.md`: how each team member used AI tools
- `infra/README.md`: infrastructure setup and blue/green details
- `log-service/release_history.md`: release history shown on the production page