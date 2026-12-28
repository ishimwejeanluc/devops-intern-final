# DevOps Intern Final Assessment

[![CI](https://github.com/ishimwejeanluc/devops-intern-final/actions/workflows/ci.yml/badge.svg)](https://github.com/ishimwejeanluc/devops-intern-final/actions/workflows/ci.yml)

**Name:** Ishimwe Jean Luc
**Submission date:** 2026-12-27

An end-to-end pipeline for a containerized NGINX web app:

- shell tooling and a hardened Docker image;
- CI that lints, builds, tests and publishes to GitHub Container Registry (GHCR);
- deployment to Nomad with a Consul health check;
- log aggregation with Loki, Promtail and Grafana.

Every output in this README was observed on a real run. Each block states the date it was captured.

## Contents

- [Architecture](#architecture)
- [Prerequisites](#prerequisites)
- [Quick Start](#quick-start)
- [Repository layout](#repository-layout)
- [Task 1: Reference application](#task-1-reference-application)
- [Task 2: Shell scripts](#task-2-shell-scripts)
- [Task 3: Docker image](#task-3-docker-image)
- [Task 4: CI/CD pipeline](#task-4-cicd-pipeline-github-actions)
- [Task 5: Nomad deployment](#task-5-nomad-deployment)
- [Task 6: Log aggregation](#task-6-log-aggregation-loki-promtail-grafana)
- [Troubleshooting](#troubleshooting)
- [Known limitations](#known-limitations)

## Architecture

```mermaid
flowchart LR
    dev[Source code<br/>GitHub] -->|push / PR| ci[GitHub Actions<br/>lint → build → test → publish]
    ci -->|main only:<br/>:sha and :latest| ghcr[(GHCR<br/>ghcr.io/ishimwejeanluc/devops-intern-final)]
    ghcr -->|docker pull :sha| nomad[Nomad 2.1.1<br/>job nginx-app]
    nomad -->|register + /healthz check| consul[Consul 2.1.1]
    nomad --> app[NGINX container<br/>:8080 → dynamic port]
    app -->|stdout JSON access logs| promtail[Promtail]
    promtail -->|push| loki[(Loki)]
    loki --> grafana[Grafana Explore]
```

The same flow in plain text:

```
Source → GitHub Actions (lint, build, test) → GHCR (:sha, :latest) → Nomad + Consul → NGINX → Promtail → Loki → Grafana
```

## Prerequisites

The versions below are the ones this project was built and tested with, on macOS 12.7.6 (x86_64).

| Tool | Version | Used for | Installed from |
|---|---|---|---|
| Docker Engine | 26.1.4 (client 26.1.3, via OrbStack 1.6.3) | Building and running images | OrbStack |
| Docker Compose | v2.27.3 | Loki, Promtail and Grafana stack | Bundled with OrbStack |
| Nomad | 2.1.1 | Scheduling the app | Official binary, releases.hashicorp.com (SHA256 checked) |
| Consul | 2.1.1 | Service registration and health check | Official binary, releases.hashicorp.com (SHA256 checked) |
| ShellCheck | 0.12.0 | Linting `scripts/` | Official release binary |
| Hadolint | 2.17.0 | Linting `app/Dockerfile` | Official release binary |
| git, curl | 2.37.1, 8.7.1 | Cloning, health checks | macOS |

Container images are pinned as well: `nginx:1.30.9-alpine-slim`, `grafana/loki:3.6.24`, `grafana/promtail:3.6.11` and `grafana/grafana:13.4.1`. The CI linters run as `koalaman/shellcheck:v0.12.0` and `hadolint/hadolint:v2.17.0`.

ShellCheck and Hadolint are only needed to lint locally. CI runs them in containers.

## Quick Start

Docker must be running. Consul and Nomad run in the foreground, so give each one its own terminal (commands 3 and 4).

```bash
git clone https://github.com/ishimwejeanluc/devops-intern-final.git
cd devops-intern-final
consul agent -dev -client=127.0.0.1 -bind=127.0.0.1 -node=dev                                # terminal 1
nomad agent -dev -bind=127.0.0.1 -network-interface=lo0 -consul-address=127.0.0.1:8500       # terminal 2 (Linux: -network-interface=lo)
nomad job run nomad/nginx-app.nomad.hcl
docker compose -f monitoring/docker-compose.yaml up -d
scripts/healthcheck.sh "http://$(docker port "$(docker ps -q --filter label=service=nginx-app)" 8080)/healthz"
open http://localhost:3000    # Grafana → Explore → {job="nginx-app"}   (Linux: xdg-open)
```

What to expect:

- **`nomad job run`** pulls the image from GHCR and ends with `Deployment completed successfully`.
- **`healthcheck.sh`** prints `HEALTHY: HTTP 200` and exits 0. Nomad assigns a dynamic host port, so the command looks it up with `docker port`.
- **Grafana** needs no login. On its first start it can take about 3 minutes before it answers (see [Troubleshooting](#troubleshooting)).

Verified on 2026-12-27 from a fresh `git clone` of this branch, with the GHCR image removed locally first so Nomad had to pull it:

```text
$ nomad job run nomad/nginx-app.nomad.hcl          # excerpt
Job Version = 0
Status      = successful
Description = Deployment completed successfully

$ scripts/healthcheck.sh "http://$(docker port "$(docker ps -q --filter label=service=nginx-app)" 8080)/healthz"
[2026-12-27T09:55:35Z] Checking http://127.0.0.1:30319/healthz (timeout 5s)
[2026-12-27T09:55:36Z] HEALTHY: HTTP 200 in 0.014377s
```

Grafana answered after about 90 s, and two test requests that returned 404 were queryable in Loki with their `nomad_alloc_id` label.

To stop everything, run `nomad job stop -purge nginx-app` and `docker compose -f monitoring/docker-compose.yaml down`, then press Ctrl-C in the Nomad and Consul terminals.

## Repository layout

```
devops-intern-final/
├── README.md
├── .gitignore                      # secrets, IDE files, agent data directories
├── .github/workflows/ci.yml        # lint → build → test → publish
├── app/
│   ├── Dockerfile                  # pinned base, non-root, port 8080, HEALTHCHECK, BUILD_SHA
│   ├── .dockerignore               # allowlist: only the files the image needs
│   ├── nginx.conf                  # /healthz, JSON access logs, non-root paths
│   ├── index.html, style.css       # vendored page, adapted (name, date, build SHA)
│   └── LICENSE                     # upstream MIT licence
├── scripts/
│   ├── sysinfo.sh                  # system information report
│   └── healthcheck.sh              # HTTP 200 check with exit codes
├── nomad/nginx-app.nomad.hcl       # service job (replaces the upstream Kubernetes manifest)
├── monitoring/
│   ├── docker-compose.yaml         # Loki, Promtail, Grafana
│   ├── loki-config.yaml
│   ├── promtail-config.yaml
│   └── loki_setup.md               # labels, LogQL queries, results, problems
└── docs/screenshots/               # Grafana Explore evidence
```

## Task 1: Reference application

The app is vendored from [Vinitparmar03/Kubernetes_nginx_static_web](https://github.com/Vinitparmar03/Kubernetes_nginx_static_web) at commit `c09d6d0b84223d49e26c27faf1d6e9aa4f6baca2`. It is MIT licensed, and its licence is kept in [`app/LICENSE`](app/LICENSE). Upstream ships a Dockerfile, a static `index.html`/`style.css`, and a Kubernetes Deployment and Service.

| Upstream | This repository |
|---|---|
| `FROM nginx:alpine` (unpinned), runs as root on port 80, `COPY .` of the whole context | `app/Dockerfile`: pinned `nginx:1.30.9-alpine-slim`, UID 101, port 8080, `HEALTHCHECK`, explicit `COPY` |
| Default NGINX config | `app/nginx.conf`: `/healthz`, JSON access logs, non-root paths |
| `index.html`: generic page | Adds name, assessment date and the `BUILD_SHA` build identifier, and credits upstream |
| `k8s/nginx_deployment.yml` | Replaced by the Nomad job [`nomad/nginx-app.nomad.hcl`](nomad/nginx-app.nomad.hcl) |

The Git history shows this. `chore: vendor reference nginx app from upstream` imports the files unchanged, the following commits adapt them, and `feat: replace kubernetes manifests with nomad job` removes the manifest.

## Task 2: Shell scripts

| Script | Purpose |
|---|---|
| [`scripts/sysinfo.sh`](scripts/sysinfo.sh) | Prints user and effective UID, hostname, kernel release, ISO-8601 UTC date, root disk usage, memory usage and Docker daemon status |
| [`scripts/healthcheck.sh [URL]`](scripts/healthcheck.sh) | Checks that `URL` returns HTTP 200. The default URL is `http://localhost:8080`; the timeout is set by `HEALTHCHECK_TIMEOUT` (default 5 s) |

`healthcheck.sh` exit codes:

| Code | Meaning |
|---|---|
| 0 | Healthy: HTTP 200 |
| 1 | Unhealthy: the server answered with a status other than 200 |
| 2 | Unreachable: connection refused, DNS failure, timeout or TLS error |
| 3 | Usage error, invalid URL or `curl` missing |

### POSIX compliance and `pipefail`

The assessment asks for POSIX-compliant scripts that start with `set -euo pipefail`. On some systems these two requirements conflict:

- `set -o pipefail` was only added to POSIX in the 2024 edition, and some `/bin/sh` implementations do not support it yet. I tested this locally:

  ```text
  ubuntu:24.04   dash 0.5.12-6ubuntu5   sh: pipefail FAILS (sh: 1: set: Illegal option -o pipefail)
  alpine:3.22    BusyBox v1.37.0        sh: pipefail OK
  ```

- Ubuntu 24.04 is the GitHub Actions runner OS, so a `#!/bin/sh` script with `set -euo pipefail` would crash there on line 2.

How it is handled:

1. **The script bodies are POSIX sh.** They use no bash-only features (no `local`, `[[ ]]`, arrays or `${var,,}`). This is enforced with `shellcheck --shell=sh`, locally and in CI.
2. **The interpreter is bash** (`#!/usr/bin/env bash`), because bash supports `pipefail` everywhere the scripts run: the CI runner, macOS and typical Linux hosts.
3. **Verified under a non-bash shell.** Both scripts were also run with BusyBox `sh` in `alpine:3.22` (no bash installed). The exit codes were the same: 0 for 200, 1 for 404, 2 for unreachable.

### Verification

```bash
shellcheck --shell=sh --severity=style scripts/*.sh   # no findings
git ls-files -s scripts/                              # both tracked as 100755 (executable)
```

Sample `sysinfo.sh` output (2026-12-27, macOS 12.7.6):

```text
$ scripts/sysinfo.sh

== User ==
Username:      lukatoni
Effective UID: 501

== Host ==
Hostname:       Lukatoni.local
Kernel release: 21.6.0

== Date (ISO-8601, UTC) ==
2026-12-27T09:50:36Z

== Disk usage (root filesystem) ==
Filesystem       Size   Used  Avail Capacity iused     ifree %iused  Mounted on
/dev/disk1s5s1  233Gi   14Gi   16Gi    49%  502388 162883280    0%   /

== Memory usage ==
Total: 8192 MiB  Used: 6048 MiB  Available: 2144 MiB  (73.8% used)

== Docker ==
Docker daemon: running (server version 26.1.4)
```

On Linux the memory figures come from `/proc/meminfo`. That path was tested in an `ubuntu:24.04` container and runs on every CI run in the `test` job.

Sample `healthcheck.sh` output against the local container (2026-12-27; the exit-3 case is from 2026-12-22):

```text
$ scripts/healthcheck.sh
[2026-12-27T09:50:38Z] Checking http://localhost:8080 (timeout 5s)
[2026-12-27T09:50:38Z] HEALTHY: HTTP 200 in 0.006995s                         → exit 0
$ scripts/healthcheck.sh http://localhost:8080/missing
[2026-12-27T09:50:38Z] Checking http://localhost:8080/missing (timeout 5s)
[2026-12-27T09:50:38Z] UNHEALTHY: HTTP 404 in 0.009635s (expected 200)       → exit 1
$ scripts/healthcheck.sh http://localhost:9999/healthz
[2026-12-27T09:50:38Z] Checking http://localhost:9999/healthz (timeout 5s)
curl: (7) Failed to connect to localhost port 9999 after 2 ms: Couldn't connect to server
[2026-12-27T09:50:38Z] UNREACHABLE: curl exit code 7 (see curl error above)  → exit 2
$ scripts/healthcheck.sh localhost:8080
[2026-12-22T22:30:43Z] ERROR: URL must start with http:// or https:// (got: localhost:8080)   → exit 3
```

## Task 3: Docker image

| File | Purpose |
|---|---|
| [`app/Dockerfile`](app/Dockerfile) | Image based on pinned `nginx:1.30.9-alpine-slim` (build context: `app/`) |
| [`app/nginx.conf`](app/nginx.conf) | Port 8080, `/healthz`, JSON access logs, non-root paths |
| [`app/.dockerignore`](app/.dockerignore) | Allowlist, so only `nginx.conf`, `index.html` and `style.css` enter the build context |

Key decisions:

- **Pinned stable base image.** `nginx:1.30.9-alpine-slim` (NGINX stable branch, Alpine, slim variant), never `latest`. The final image is **18.8 MB**, well under the 60 MB limit.
- **Non-root.** The container runs as `nginx` (UID 101), set with `USER 101:101`. The config therefore drops the `user` directive, listens on unprivileged port **8080**, and keeps the PID file and temp paths in `/tmp`.
- **Build identifier.** `ARG BUILD_SHA` (default `dev`) replaces the `__BUILD_SHA__` placeholder in the page. It is also recorded as the `org.opencontainers.image.revision` label.
- **Health.** `GET /healthz` returns `200 ok` and has access logging turned off, so probes do not flood the logs. `HEALTHCHECK` calls it with BusyBox `wget`, because the slim image has no `curl`.
- **Logs.** Access logs are written to stdout as one JSON object per request, ready for Loki's `| json` parser. `server_tokens off` hides the NGINX version.

Commands and observed output (2026-12-27, OrbStack Docker 26.1.4):

```text
$ docker build --build-arg BUILD_SHA="$(git rev-parse HEAD)" -t devops-intern-final:local app/
sha256:b486f350140fff1ee3604c2dca72ec1d1524011dc5fc4951acc915c07d27f702

$ docker images devops-intern-final:local
REPOSITORY            TAG       IMAGE ID       CREATED         SIZE
devops-intern-final   local     b486f350140f   2 seconds ago   18.8MB

$ docker run -d --name nginx-app -p 8080:8080 devops-intern-final:local
ef1f50e84d90a88666f7b5f81156597d05634c2e20e4ce847ad7da3f26e3d2ae

$ curl -i http://localhost:8080/healthz
HTTP/1.1 200 OK
Server: nginx
Content-Type: text/plain
Content-Length: 3
X-Content-Type-Options: nosniff
X-Frame-Options: DENY

ok

$ curl -i http://localhost:8080/          # headers, then the relevant lines of the body
HTTP/1.1 200 OK
Server: nginx
Content-Type: text/html
Content-Length: 1329
X-Content-Type-Options: nosniff
X-Frame-Options: DENY
...
    <title>DevOps Intern Final Assessment</title>
            <dd><code id="build-sha">23804a5c5b38e370438226712c0f1fe7678bf09d</code></dd>

$ docker inspect -f '{{.State.Health.Status}}' nginx-app
healthy

$ docker exec nginx-app id
uid=101(nginx) gid=101(nginx) groups=101(nginx)

$ hadolint app/Dockerfile                 # no findings
```

The `Date`, `Connection`, `ETag` and `Last-Modified` headers are left out above.

## Task 4: CI/CD pipeline (GitHub Actions)

Workflow: [`.github/workflows/ci.yml`](.github/workflows/ci.yml). It runs on push to `main` and `feature/**`, on pull requests to `main`, and on manual dispatch.

```
lint ──► build ──► test ──► publish (push to main only)
```

| Job | What it does |
|---|---|
| `lint` | Runs ShellCheck (`koalaman/shellcheck:v0.12.0`) on `scripts/*.sh` and Hadolint (`hadolint/hadolint:v2.17.0`) on `app/Dockerfile` |
| `build` | Builds the image with `BUILD_SHA=${{ github.sha }}`, fails if the image is 60 MB or larger, and exports it with `docker save` as a workflow artifact |
| `test` | Loads that same artifact, starts the container and waits for Docker's health status to be `healthy`. It then runs `healthcheck.sh` on `/` and `/healthz` (a failure fails the job), checks that a 404 returns exit code 1, checks that the page carries the commit SHA and that the UID is not 0, and runs `sysinfo.sh` on the runner |
| `publish` | Logs in to `ghcr.io` with `GITHUB_TOKEN` and pushes `ghcr.io/ishimwejeanluc/devops-intern-final:<sha>` and `:latest` |

Design decisions:

- **Build once, promote the same image.** `test` and `publish` both use the image archive produced by `build`, so the image pushed to GHCR is the exact image that was tested.
- **Publish only on push to `main`.** The `publish` job runs only when `github.event_name == 'push' && github.ref == 'refs/heads/main'`. Pull requests and feature branches stop after `test`.
- **Least privilege.** The workflow default is `permissions: contents: read`, and only `publish` gets `packages: write`. No personal access tokens or stored secrets are used, because the built-in `GITHUB_TOKEN` is enough for GHCR.
- **Pinned dependencies.** Third-party actions are pinned to full commit SHAs, with the version in a comment. A tag can be moved to different code; a SHA cannot.
- **Other details.** `concurrency` cancels superseded runs on the same branch, each job has a `timeout-minutes`, and container logs are printed when a test fails. The workflow was checked with `actionlint` 1.7.12 (no findings) before the first push.

Observed runs:

```text
run #3   push feature/devops-pipeline (24b345f)        lint ✅  build ✅  test ✅  publish skipped (not main)
run #4   pull_request #1                               lint ✅  build ✅  test ✅  publish skipped (not a push)
run #5   push main, merge of PR #1 (4441214)           lint ✅  build ✅  test ✅  publish ✅
run #10  push feature/nomad-and-monitoring (5c14e5c)   lint ✅  build ✅  test ✅  publish skipped (not main)
run #12  push main, merge of PR #2 (14aba8f)           lint ✅  build ✅  test ✅  publish ✅
```

- Run #5: https://github.com/ishimwejeanluc/devops-intern-final/actions/runs/51338370267
- Run #12: https://github.com/ishimwejeanluc/devops-intern-final/actions/runs/52088822242

### Published image

The package is public, so Nomad can pull it without credentials. When run #5 published the first image, it was pulled with an empty Docker config, so the pull was anonymous.

The image from run #12 was checked on 2026-12-27:

```text
$ docker pull ghcr.io/ishimwejeanluc/devops-intern-final:14aba8ffe2fe7dd9f5844205410d129669d84902
$ docker pull ghcr.io/ishimwejeanluc/devops-intern-final:latest
$ docker images ghcr.io/ishimwejeanluc/devops-intern-final --format '{{.Tag}} {{.ID}} {{.Size}}'
14aba8ffe2fe7dd9f5844205410d129669d84902 c73ad7fb4411 18.8MB
latest c73ad7fb4411 18.8MB
$ docker inspect -f '{{.Config.User}} {{index .Config.Labels "org.opencontainers.image.revision"}}' ghcr.io/ishimwejeanluc/devops-intern-final:14aba8f…
101:101 14aba8ffe2fe7dd9f5844205410d129669d84902
```

`:<sha>` and `:latest` point to the same image ID. The page, the OCI revision label and the tag all carry the merge commit SHA, so a running container can be traced back to the commit that built it. Nomad deploys the SHA tag, never `latest`.

## Task 5: Nomad deployment

Job file: [`nomad/nginx-app.nomad.hcl`](nomad/nginx-app.nomad.hcl). It replaces the upstream Kubernetes manifest.

### Local cluster

Nomad 2.1.1 and Consul 2.1.1 come from the official HashiCorp precompiled binaries (releases.hashicorp.com, `darwin_amd64`), with SHA256 checksums checked against the published `SHA256SUMS`. Both run as single-node dev agents, as shown in the [Quick Start](#quick-start).

Nomad's Docker driver uses `/var/run/docker.sock`, which OrbStack links to its Docker engine, so no extra driver configuration is needed. `nomad node status -verbose` reported `driver.docker.version = 26.1.4` and `consul.version = 2.1.1`.

### Job design

| Requirement | Implementation |
|---|---|
| Service job, one group, one Docker task | `type = "service"`, group `web`, task `nginx` with `driver = "docker"` |
| Image from GHCR by tag, parameterised | `image = "${var.image_repo}:${var.image_tag}"`. `image_tag` defaults to the SHA published from `main`; `latest` or an empty value is rejected |
| 100 MHz CPU, 64 MB memory | `resources { cpu = 100, memory = 64 }`. Observed usage is about 3.8 MiB, so no deviation is needed |
| Dynamic port `http` → 8080 | `network { port "http" { to = 8080 } }` |
| Consul service and HTTP check | Service `nginx-app`, check `GET /healthz` with `interval = "10s"` and `timeout = "2s"` |
| Update stanza | `max_parallel = 1`, `min_healthy_time = "10s"`, `healthy_deadline = "2m"`, `auto_revert = true`, plus `canary = 1`, `auto_promote = true` and `progress_deadline = "3m"` (see below) |
| Restart policy | 2 attempts in 30m, 15s delay, then `mode = "fail"` to hand over to rescheduling |
| Reschedule policy | Exponential back-off from 30s to 10m, unlimited |
| Graceful shutdown | `shutdown_delay = "5s"`: deregister from Consul before stopping the container |
| Log labels | Docker label `service = "nginx-app"`, which Promtail uses to find the container |

**Why a canary.** With `count = 1`, a plain rolling update stops the only allocation before starting its replacement. In the first auto-revert test (without a canary), `/healthz` on the running allocation returned `000` as soon as a bad version was submitted. With `canary = 1` and `auto_promote = true`, the new version runs next to the old one, and the old allocation is only stopped after the new one is healthy.

**Why `progress_deadline = "3m"`.** `healthy_deadline` applies to each allocation. A failing allocation is rescheduled, and the *deployment* only fails, triggering `auto_revert`, when `progress_deadline` expires. With the default 10m the revert started after about 10 minutes; with 3m it started after about 3 minutes.

### Commands and observed output

Validation and the first submission (2026-12-23):

```text
$ nomad job validate nomad/nginx-app.nomad.hcl
Job validation successful

$ nomad job validate -var image_tag=latest nomad/nginx-app.nomad.hcl
:0,0-0: Invalid value for cmd variable; The image_tag must be a commit SHA published by CI, not "latest" or empty.

$ nomad job plan nomad/nginx-app.nomad.hcl
+ Job: "nginx-app"
+ Task Group: "web" (1 create)
  + Task: "nginx" (forces create)

Scheduler dry-run:
- All tasks successfully allocated.

$ nomad job run nomad/nginx-app.nomad.hcl          # excerpt
==> 2026-12-23T15:38:35+02:00: Monitoring evaluation "4dd96395"
    2026-12-23T15:38:35+02:00: Allocation "26549ef6" created: node "db92f4fd", group "web"
==> 2026-12-23T15:38:35+02:00: Monitoring deployment "aad082d5"
ID          = aad082d5
Job ID      = nginx-app
Job Version = 0
Status      = successful
Description = Deployment completed successfully
```

Upgrade to the image published from PR #2 (2026-12-27). The plan shows the canary, and the old allocation stops only after the new one is healthy:

```text
$ nomad job plan nomad/nginx-app.nomad.hcl
+/- Job: "nginx-app"
+/- Task Group: "web" (1 canary, 1 ignore)
  +/- Task: "nginx" (forces create/destroy update)
    +/- Config {
      +/- image: "ghcr.io/ishimwejeanluc/devops-intern-final:44412146f97e1adafe7046f3a4b0de8a20ff574e" => "ghcr.io/ishimwejeanluc/devops-intern-final:14aba8ffe2fe7dd9f5844205410d129669d84902"

$ nomad job run nomad/nginx-app.nomad.hcl          # excerpt
ID          = 9fea6364
Job ID      = nginx-app
Job Version = 7
Status      = successful
Description = Deployment completed successfully

Deployed
Task Group  Auto Revert  Promoted  Desired  Canaries  Placed  Healthy  Unhealthy  Progress Deadline
web         true         true      1        1         1       1        0          2026-12-27T11:42:53+02:00

$ nomad job status nginx-app                       # allocations
ID        Node ID   Task Group  Version  Desired  Status    Created     Modified
8f73f839  db92f4fd  web         7        run      running   30s ago     8s ago
07165d8e  db92f4fd  web         6        stop     complete  50m26s ago  1s ago

$ curl -s http://127.0.0.1:28198/ | grep build-sha
<dd><code id="build-sha">14aba8ffe2fe7dd9f5844205410d129669d84902</code></dd>
```

Allocation and Consul health (2026-12-23):

```text
$ nomad alloc status 4eb2fb19          # excerpt
Client Status       = running
Deployment Health   = healthy
*http  yes      127.0.0.1:23951 -> 8080
CPU        Memory          Disk
0/100 MHz  3.8 MiB/64 MiB  300 MiB

$ curl -s http://127.0.0.1:8500/v1/health/checks/nginx-app | jq -r '.[] | "\(.Name): \(.Status) | \(.Output)"'
nginx-app-healthz: passing | HTTP GET http://127.0.0.1:23951/healthz: 200 OK Output: ok
```

### Auto-revert test

A tag that does not exist in GHCR was deployed while `/healthz` on the running allocation was polled every 5 seconds (2026-12-23):

```bash
nomad job run -detach -var image_tag=0000000000000000000000000000000000000000 nomad/nginx-app.nomad.hcl
```

```text
+  3s  latest deployment: running     old alloc /healthz: 200
+100s  latest deployment: running     old alloc /healthz: 200
+194s  latest deployment: successful  old alloc /healthz: 200
availability during the bad rollout: 77/77 checks returned 200

$ nomad job deployments nginx-app
ID        Job ID     Job Version  Status      Description
4637888d  nginx-app  5            successful  Deployment completed successfully
3465a4f3  nginx-app  4            failed      Failed due to progress deadline - rolling back to job version 3
4583242c  nginx-app  3            successful  Deployment completed successfully
```

Version 4 (the bad tag) never became healthy. The deployment failed at the progress deadline, and Nomad rolled back to version 3 (creating version 5). The original allocation served traffic throughout.

## Task 6: Log aggregation (Loki, Promtail, Grafana)

Full details are in [`monitoring/loki_setup.md`](monitoring/loki_setup.md): the label set, what is and is not collected, four queries with their results, and the problems hit along the way.

| Component | Image | Role |
|---|---|---|
| Loki | `grafana/loki:3.6.24` | Stores logs, on `127.0.0.1:3100`, with 7-day retention |
| Promtail | `grafana/promtail:3.6.11` | Finds the Nomad nginx container through the Docker API (label `service=nginx-app`) and ships its stdout/stderr |
| Grafana | `grafana/grafana:13.4.1` | Explore UI on `127.0.0.1:3000`, with the Loki data source provisioned from the compose file |

```bash
docker compose -f monitoring/docker-compose.yaml up -d
curl -s http://127.0.0.1:3100/ready    # prints "ready" once the ingester has settled (about 2 minutes in the clean-clone test)
```

Every stream carries these labels: `job`, `container`, `nomad_alloc_id`, `service`, `stream` and `log_type`. `log_type` is `access` for nginx JSON lines and `other` for entrypoint output.

Query that isolates non-200 responses:

```logql
{job="nginx-app", log_type="access"} | json | status != 200
```

The query was run in Grafana Explore on 2026-12-27, after sending 13 requests that returned 200, four that returned 404 and one that returned 405. `line_format` was added for readability:

![Grafana Explore showing the 5 non-200 NGINX requests](docs/screenshots/grafana-explore-non200.png)

Grafana allows anonymous admin access and has no login form, so no password is committed. This is acceptable only because both ports are bound to `127.0.0.1` (see [Known limitations](#known-limitations)).

## Troubleshooting

These problems all happened while building this project.

**1. `set -o pipefail` fails under `/bin/sh` on Ubuntu**
- **Symptom:** `sh: 1: set: Illegal option -o pipefail` when the scripts ran with `#!/bin/sh` on `ubuntu:24.04`, the same OS as the GitHub Actions runner.
- **Cause:** Ubuntu's `/bin/sh` is dash 0.5.12, which does not support `pipefail` yet. It was only added to POSIX in 2024.
- **Fix:** keep the bodies POSIX (checked with `shellcheck --shell=sh`) and run them with `#!/usr/bin/env bash`. See [Task 2](#posix-compliance-and-pipefail).

**2. Rolling update took the app down (`count = 1`)**
- **Symptom:** during the first auto-revert test, `/healthz` on the running allocation returned `000` as soon as a broken version was submitted. The revert only happened about 10 minutes later.
- **Cause:** with one instance and `max_parallel = 1`, Nomad stops the old allocation before the new one is healthy. The deployment only fails at `progress_deadline`, which defaults to 10m.
- **Fix:** `canary = 1`, `auto_promote = true` and `progress_deadline = "3m"`. In the re-test, 77/77 health checks returned 200 and the revert started after about 3 minutes.

**3. The reverted version could not start after the Mac slept**
- **Symptom:** after that first revert, the restored version failed with image pull errors (DNS timeouts inside OrbStack). It recovered on its own once the network was back.
- **Cause:** Nomad's Docker driver garbage-collects unused images after about 3 minutes by default, so the old image was gone. The Mac had also gone to sleep, so the re-pull failed.
- **Fix:** none needed in the job. Keep the machine awake during tests. In production, nodes have stable network access, or the GC delay can be raised with the Docker plugin's `gc.image_delay` setting.

**4. Nomad rejected the `image_tag` validation rule**
- **Symptom:** `nomad job validate` failed on a validation `condition` that used `regex()`/`length()` to check for a 40-character SHA, even though the tag was valid.
- **Cause:** Nomad's HCL variable validation does not support those functions.
- **Fix:** a simpler rule, `var.image_tag != "latest" && var.image_tag != ""`, which still blocks the two dangerous values. Its rejection of `latest` is shown in [Task 5](#commands-and-observed-output).

**5. `JSONParserErr` in LogQL metric queries**
- **Symptom:** `sum by (status) (count_over_time({job="nginx-app"} | json [5m]))` returned an extra series with `__error__="JSONParserErr"`.
- **Cause:** the nginx entrypoint prints plain-text start-up lines on stdout next to the JSON access logs.
- **Fix:** a Promtail `match` stage labels lines that start with `{` as `log_type="access"` and everything else as `log_type="other"`. Queries select `log_type="access"`.

**6. Loki and Grafana not ready right after `docker compose up -d`**
- **Symptom:** on 2026-12-27, `curl http://127.0.0.1:3100/ready` returned `Ingester not ready: waiting for 15s after being ready` for about 2 minutes after the container started. Grafana returned `000` for about 3 minutes on its first start and for about 90 s on a later start.
- **Cause:** Loki's ingester only reports ready 15 s after it joins its ring, which took longer on this laptop. Logs pushed in the meantime were still stored and queryable. Grafana runs database migrations on first start, which is slow on a busy laptop.
- **Fix:** wait and retry. Neither is an error. The Loki image is distroless (it has no shell), so readiness is checked from the host rather than with a Docker `HEALTHCHECK`.

**7. Docker builds failed because the OrbStack disk was full**
- **Symptom:** early in Phase 2, Docker operations failed and OrbStack reported its disk at 100% (159 MB free).
- **Cause:** old images and build cache had filled the host disk that OrbStack uses.
- **Fix:** free disk space on the Mac (about 21 GB free afterwards), which left about 18.8 GB available to OrbStack.

## Known limitations

- **Dev-mode agents.** Nomad and Consul run with `-dev`: a single node, in-memory state, no ACLs, no TLS and no gossip encryption. State is lost when the agents stop, so this is not a production cluster.
- **Single instance.** `count = 1` on one node, so there is no high availability. The canary prevents downtime during updates, but not on node failure.
- **Grafana without authentication.** Anonymous access with the Admin role and no login form. It is safe only because the port is bound to `127.0.0.1`. A real setup would disable anonymous access and read the admin password from a secret store.
- **No TLS anywhere.** The app, Loki and Grafana all use plain HTTP on localhost.
- **Promtail is deprecated.** Grafana has moved to Alloy. 3.6.11 is the last Promtail release; it works with Loki 3.6, but a long-lived setup should migrate to Alloy.
- **Logs come from the Docker API, not Nomad's log files.** Promtail reads the container's stdout and stderr through `docker.sock`, not the files under Nomad's `alloc/logs`. This is simpler, but it ties log collection to the Docker driver.
- **`docker.sock` is mounted into Promtail** (read-only). This still gives the container broad access to the Docker API, which is acceptable for a local lab only.
- **Duplicate log lines after a restart.** After the monitoring stack was restarted, some lines appeared twice in Loki. The cause was not investigated (see `loki_setup.md`).
- **`image_tag` must be bumped by hand.** After each merge to `main`, the default tag in the Nomad job is updated in a commit. Nothing deploys automatically from CI to Nomad, because the local cluster cannot be reached from GitHub.
- **No optional extension** from section 5 of the assessment is implemented.

## Progress

- [x] Phase 1: Repository initialization
- [x] Phase 2: NGINX application and Docker
- [x] Phase 3: Linux shell scripting
- [x] Phase 4: GitHub Actions CI/CD
- [x] Phase 5: Nomad deployment
- [x] Phase 6: Loki log aggregation
- [x] Phase 7: Documentation
- [ ] Phase 8: Release `v1.0.0`
