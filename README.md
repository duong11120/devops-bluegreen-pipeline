# Blue/green CI/CD pipeline for a small web service

A university DevOps project (Tampere University, COMP-SE-140, autumn 2026) where a team of four built an IP blocklist service and, more importantly, the delivery process around it: every change goes through a reviewed merge request, is built and tested automatically, and reaches production through a **blue/green deployment** that can be rolled back from an admin panel.

> **My role:** I designed and built the **CI/CD pipeline** (`.gitlab-ci.yml`): build and test stages, security scans, the blue/green deploy flow, deployment gating, CI/CD variables and the DORA measurement. I also reviewed teammates' merge requests and debugged production issues.
>
> The other roles were infrastructure and Ansible (blue/green gateway), the admin panel and monitoring, and the backend services.

The course deployment ran on a cPouta (CSC) virtual machine, which has since been shut down, so there is no live demo.

---

## Architecture

```mermaid
flowchart LR
    U[Users] -->|HTTPS| G[Nginx gateway<br/>Let's Encrypt, security headers]
    CI[GitLab CI] -->|SSH + Ansible| VM

    subgraph VM[cPouta VM]
        G -->|prod.| A[Active colour<br/>api · log · blocklist · admin]
        G -->|pre.| S[Standby colour<br/>new version under test<br/>or previous version]
        A --> DB[(Postgres 17<br/>prod + test DB)]
        S --> DB
        M[cAdvisor + Prometheus] -.-> A
        M -.-> S
    end
```

| Component | Technology | Responsibility |
|---|---|---|
| api-service | Python, Flask | Public entry point; records suspicious requests and blocks IPs |
| log-service | Python, Flask | Serves the release history |
| blocklist-service | Python, Flask, Postgres | Blocklist, whitelist, blocked IPs; protected with an API key |
| admin-service | Node.js, Express | Admin panel: container status, block/whitelist, **Rollback** and **Discard Old** |
| Gateway | Nginx | HTTPS, routes `prod.` and `pre.` to the right colour |
| Infrastructure | Ansible | VM setup, deploy, switch, rollback |
| CI/CD | GitLab CI, Podman | Build, test, scan, deliver, blue/green deploy |

---

## The pipeline

```mermaid
flowchart LR
    subgraph every[Every merge request]
        B[build<br/>unit tests in Dockerfile] --> T[smoke-test<br/>GET /health] --> SC[scan<br/>SAST · secrets · KICS]
    end
    subgraph main[Main only]
        D[deliver] --> DG[deploy-green] --> TG[test-green] --> SW[switch]
    end
    SC --> D
    DG -. fails .-> X[discard-failed-green]
    TG -. fails .-> X
```

**How a change reaches production**

1. **build**: each of the four services is built as a matrix job with Podman. Unit tests run *inside* a multi-stage Dockerfile, and the final stage copies a marker file from the test stage, so **an image that fails its tests cannot be built at all**. Images are tagged with the commit SHA.
2. **smoke-test**: the freshly built image is started as a GitLab service and must answer `/health`.
3. **scan**: GitLab SAST (Semgrep), Secret Detection and KICS (infrastructure as code).
4. **deploy-green**: Ansible backs up the production database, recreates a test database as a copy of production, runs migrations on it, and starts the new version in the idle colour behind `pre.`.
5. **test-green**: the new version is checked through `pre.` before any user sees it.
6. **switch**: the gateway moves `prod.` to the new colour; the previous version stays on `pre.` so it can be rolled back from the admin panel. This job is recorded as a GitLab `production` deployment, which is the data source for DORA.
7. **discard-failed-green**: if deploy-green or test-green fails, the new version is removed automatically and production is never touched.

**Design decisions**

- **Podman instead of Docker-in-Docker**: the course runner did not support privileged Docker-in-Docker.
- **Deploy gate**: deploy jobs only run on `main` when `VM_HOST` is set and `DEPLOY_ENABLED == "true"`, so pipeline changes could be merged before the VM existed.
- **Protected variables**: the 15 CI/CD variables (SSH key, DB passwords, API key, admin hash, etc.) are only available on `main`, so feature branches cannot deploy.
- **Add-only migrations**: both colours share one database, so migrations only add tables or columns. The old version keeps working, which keeps rollback safe (expand/contract).

---

## Results (9.–23.11.2026)

| DORA metric | Result |
|---|---|
| Deployment frequency | 6 successful production deployments in 14 days |
| Lead time for changes | 17–40 min from merge to production (pipeline ~17 min, the rest was shared-runner queue) |
| Change failure rate | 0 % in production; 1 of 7 releases failed in the green slot and never reached users |
| Failed deployment recovery | Same day (fix merged and deployed through the normal pipeline) |

The three course test cases passed: release history update through the pipeline, **Discard Old** (`pre.` returns 500, no standby) and **Rollback** (production returns to the previous version).

---

## What went wrong and what I learned

| Problem | What I learned |
|---|---|
| Docker-in-Docker did not work on the course runner | Check the runner's capabilities before designing the pipeline |
| A release failed in deploy-green because Prometheus had no healthcheck | The blue/green design worked: users never saw the failed release |
| The cloud host failed and our only VM was offline for ~62 hours | One VM is a single point of failure; health checks don't help if the host is gone |
| **Health checks were green while real users got an empty 404.** Browsers request `/favicon.ico` automatically, and the blocklist counted that as suspicious, so two page loads blocked a visitor | `/health` only tells you the service is up, not what users see. I found it by testing as a user, fixed it and shipped it as release v1.1.0 |
| During a rollback the app briefly lost its database connection | I tested before and after the rollback, not *during* it. A continuous request loop during switch/rollback would have caught it |

---

## What I would improve next

- A readiness check before the gateway switches traffic, so rollback has no gap.
- Fail the pipeline on high-severity SAST findings instead of only reporting them.
- Store the VM's SSH host key instead of disabling host key checking, and use a separate deploy key.
- Off-site database backups and a tested restore.
- Port the pipeline to GitHub Actions.

---

## Repository structure

```
.gitlab-ci.yml          CI/CD pipeline (my main contribution)
ansible/                deploy, switch, discard and infrastructure playbooks
infra/                  gateway, Postgres, monitoring setup (see infra/README.md)
api-service/            public API (Python, Flask)
log-service/            release history (Python, Flask)
blocklist-service/      blocklist + migrations (Python, Flask, Postgres)
admin-service/          admin panel (Node.js)
docker-compose.yaml     local development
LLM.md                  how each team member used AI tools
```

## Team

Group project of four students. Roles: infrastructure & Ansible, **CI/CD pipeline (me)**, admin panel & monitoring, backend services.
