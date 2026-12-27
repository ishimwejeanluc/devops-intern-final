# devops-intern-final

[![CI](https://github.com/ishimwejeanluc/devops-intern-final/actions/workflows/ci.yml/badge.svg)](https://github.com/ishimwejeanluc/devops-intern-final/actions/workflows/ci.yml)

End-to-end deployment pipeline for a containerized NGINX web application.

> Work in progress: this README is updated at the end of each phase.

## Planned architecture

```
Source Code → GitHub Actions → Docker Image → GHCR → Nomad → NGINX App → Promtail → Loki → Grafana
```

## Repository layout

| Path | Purpose |
|---|---|
| `app/` | Static site and custom NGINX configuration |
| `scripts/` | System info and health check shell scripts |
| `.github/workflows/` | CI/CD pipeline (lint, build, test, publish) |
| `nomad/` | Nomad job specification |
| `monitoring/` | Loki, Promtail and Grafana configuration |
| `docs/screenshots/` | Evidence screenshots (Grafana Explore, etc.) |

## Reference application

The app is vendored from [Vinitparmar03/Kubernetes_nginx_static_web](https://github.com/Vinitparmar03/Kubernetes_nginx_static_web) at commit `c09d6d0b84223d49e26c27faf1d6e9aa4f6baca2`. It is MIT licensed, and its license is kept in [`app/LICENSE`](app/LICENSE). The upstream project ships a Dockerfile, a static `index.html`/`style.css` and a Kubernetes Deployment and Service.

| Upstream | This repository |
|---|---|
| `FROM nginx:alpine` (unpinned), runs as root on port 80, `COPY .` of the whole context | `app/Dockerfile`: pinned `nginx:1.30.9-alpine-slim`, UID 101, port 8080, `HEALTHCHECK`, explicit `COPY` |
| Default NGINX config | `app/nginx.conf`: `/healthz`, JSON access logs, non-root paths |
| `index.html`: generic page | Adds name, assessment date and the `BUILD_SHA` build identifier, and credits upstream |
| `k8s/nginx_deployment.yml` | Replaced by the Nomad job [`nomad/nginx-app.nomad.hcl`](nomad/nginx-app.nomad.hcl) |

The Git history shows this: `chore: vendor reference nginx app from upstream` imports the files unchanged, and the following commits adapt them.

## NGINX application and Docker image

| File | Purpose |
|---|---|
| `app/index.html`, `app/style.css` | Static page (vendored, adapted) showing name, assessment date and build identifier |
| `app/nginx.conf` | Main NGINX config: port 8080, `/healthz`, JSON access logs, non-root paths |
| `app/Dockerfile` | Image based on pinned `nginx:1.30.9-alpine-slim` (build context: `app/`) |
| `app/.dockerignore` | Limits the build context to the files the image needs |

Key decisions:

- **Pinned stable base image.** `nginx:1.30.9-alpine-slim` (NGINX stable branch, Alpine, slim variant). The final image is **18.8 MB**, well under the 60 MB limit.
- **Non-root.** The container runs as `nginx` (UID 101), set with `USER 101:101`. The config therefore drops the `user` directive, listens on unprivileged port **8080**, and keeps the PID file and temp paths in `/tmp`.
- **Build identifier.** `ARG BUILD_SHA` (default `dev`) replaces the `__BUILD_SHA__` placeholder in the page. It is also recorded as the `org.opencontainers.image.revision` label.
- **Health.** `GET /healthz` returns `200 ok`. Its access logging is off so that probes do not flood the logs. A Docker `HEALTHCHECK` calls it with busybox `wget`.
- **Logs.** Access logs are written as one JSON object per request to stdout, ready for Loki's `| json` parser.

Build and run locally:

```bash
docker build --build-arg BUILD_SHA="$(git rev-parse HEAD)" -t devops-intern-final:local app/
docker run -d --name nginx-app -p 8080:8080 devops-intern-final:local
curl -i http://localhost:8080/healthz
```

Observed results (2026-12-23, OrbStack Docker 26.1.4):

```text
image size: 18.8MB
nginx: configuration file /etc/nginx/nginx.conf test is successful
HTTP/1.1 200 OK            # /healthz, body "ok"
health: healthy            # docker inspect .State.Health.Status
uid=101(nginx) gid=101(nginx) groups=101(nginx)
{"time":"2026-12-22T22:01:53+00:00","remote_addr":"192.168.215.1","method":"GET","uri":"/does-not-exist","status":404,...}
```

## Shell scripts

| Script | Purpose |
|---|---|
| `scripts/sysinfo.sh` | Prints user and effective UID, hostname, kernel release, ISO-8601 UTC date, root disk usage, memory usage and Docker daemon status |
| `scripts/healthcheck.sh [URL]` | Checks that `URL` returns HTTP 200. The default URL is `http://localhost:8080` |

`healthcheck.sh` exit codes:

| Code | Meaning |
|---|---|
| 0 | Healthy: HTTP 200 |
| 1 | Unhealthy: the server answered with a status other than 200 |
| 2 | Unreachable: connection refused, DNS failure, timeout or TLS error |
| 3 | Usage error, invalid URL or `curl` missing |

The request timeout is set by `HEALTHCHECK_TIMEOUT` (default 5 seconds).

### POSIX compliance and `pipefail`

The assessment asks for POSIX-compliant scripts that start with `set -euo pipefail`. These two requirements conflict on some systems:

- `set -o pipefail` was only added to POSIX in the 2024 edition, and some `/bin/sh` implementations do not support it yet. I tested this locally:

  ```text
  ubuntu:24.04   dash 0.5.12-6ubuntu5   sh: pipefail FAILS (sh: 1: set: Illegal option -o pipefail)
  alpine:3.22    BusyBox v1.37.0        sh: pipefail OK
  ```

- Ubuntu 24.04 is the GitHub Actions runner OS. A `#!/bin/sh` script with `set -euo pipefail` would crash there on line 2.

How it is handled:

1. **The script bodies are POSIX sh.** They use no bash-only features (no `local`, `[[ ]]`, arrays or `${var,,}`). This is enforced with `shellcheck --shell=sh`, locally and in CI.
2. **The interpreter is bash** (`#!/usr/bin/env bash`), because bash supports `pipefail` everywhere the scripts run: the CI runner, macOS and typical Linux hosts.
3. **Verified under a non-bash shell.** Both scripts were also run with BusyBox `sh` in `alpine:3.22` (no bash installed) against the running container. The exit codes were the same: 0 for 200, 1 for 404, 2 for unreachable.

### Verification

```bash
shellcheck --shell=sh --severity=style scripts/*.sh   # ShellCheck 0.12.0, POSIX sh rules: no findings
git ls-files -s scripts/                    # both scripts tracked as 100755 (executable)
```

Observed `healthcheck.sh` results against the local container:

```text
$ scripts/healthcheck.sh
[2026-12-22T22:30:43Z] HEALTHY: HTTP 200 in 0.010474s                -> exit 0
$ scripts/healthcheck.sh http://localhost:8080/missing
[2026-12-22T22:30:43Z] UNHEALTHY: HTTP 404 in 0.004650s (expected 200) -> exit 1
$ scripts/healthcheck.sh http://localhost:9999/healthz
curl: (7) Failed to connect to localhost port 9999 after 0 ms: Couldn't connect to server
[2026-12-22T22:31:23Z] UNREACHABLE: curl exit code 7 (see curl error above) -> exit 2
$ scripts/healthcheck.sh localhost:8080
[2026-12-22T22:30:43Z] ERROR: URL must start with http:// or https:// (got: localhost:8080) -> exit 3
```

`sysinfo.sh` was run on macOS 12 (the `sysctl`/`vm_stat` memory path, Docker running) and in an `ubuntu:24.04` container (the `/proc/meminfo` path, Docker reported as "not installed"). Both exited 0.

## CI/CD pipeline (GitHub Actions)

Workflow: [`.github/workflows/ci.yml`](.github/workflows/ci.yml)

```
lint ──► build ──► test ──► publish (push to main only)
```

| Job | What it does |
|---|---|
| `lint` | Runs ShellCheck (`koalaman/shellcheck:v0.12.0`) on `scripts/*.sh` and Hadolint (`hadolint/hadolint:v2.17.0`) on `app/Dockerfile` |
| `build` | Builds the image with `BUILD_SHA=$GITHUB_SHA`, fails if the image is 60 MB or larger, and exports it with `docker save` as a workflow artifact |
| `test` | Loads that same artifact, starts the container, waits for Docker's health status to be `healthy`, then checks: `healthcheck.sh` on `/` and `/healthz`, a 404 returning exit code 1, the commit SHA on the page, and a non-root UID. It also runs `sysinfo.sh` on the runner |
| `publish` | Logs in to `ghcr.io` with `GITHUB_TOKEN` and pushes `ghcr.io/ishimwejeanluc/devops-intern-final:<sha>` and `:latest` |

Design decisions:

- **Build once, promote the same image.** `test` and `publish` both use the image archive produced by `build`. The image pushed to GHCR is the exact image that was tested, not a rebuild.
- **Publish only on push to `main`.** The `publish` job has `if: github.event_name == 'push' && github.ref == 'refs/heads/main'`. Pull requests and feature branches stop after `test`.
- **Least privilege.** The workflow default is `permissions: contents: read`. Only the `publish` job is granted `packages: write`. No personal access tokens or stored secrets are used: the built-in `GITHUB_TOKEN` is enough for GHCR.
- **Pinned dependencies.** Third-party actions are pinned to full commit SHAs, with the version in a comment. A tag can be moved to different code, but a SHA cannot. The linter images use the same versions as the local toolchain.
- **Other details.** `concurrency` cancels superseded runs on the same branch. Each job has a `timeout-minutes`, and container logs are printed when a test fails.

The workflow was validated locally with `actionlint` 1.7.12 (no findings) before the first push.

Observed runs:

```text
run #3  push feature/devops-pipeline (24b345f)  lint ✅  build ✅  test ✅  publish skipped (not main)
run #4  pull_request #1                         lint ✅  build ✅  test ✅  publish skipped (not a push)
run #5  push main, merge of PR #1 (4441214)    lint ✅  build ✅  test ✅  publish ✅
```

Run #5: https://github.com/ishimwejeanluc/devops-intern-final/actions/runs/51338370267

### Published image

The package is public, so it can be pulled without logging in. That is what Nomad does in the next phase:

```bash
docker pull ghcr.io/ishimwejeanluc/devops-intern-final:latest
```

Observed result (pulled with an empty Docker config, i.e. anonymous):

```text
ghcr.io/ishimwejeanluc/devops-intern-final:latest 18.8MB
revision label: 44412146f97e1adafe7046f3a4b0de8a20ff574e  user: 101:101
[2026-12-23T13:03:14Z] HEALTHY: HTTP 200 in 0.025891s
<dd><code id="build-sha">44412146f97e1adafe7046f3a4b0de8a20ff574e</code></dd>
```

The page, the OCI revision label and the image tag all carry the same merge commit SHA, so a running container can be traced back to the exact commit that built it.

## Nomad deployment

Job file: [`nomad/nginx-app.nomad.hcl`](nomad/nginx-app.nomad.hcl). It replaces the upstream Kubernetes manifest.

### Local cluster

Nomad 2.1.1 and Consul 2.1.1 were installed from the official HashiCorp precompiled binaries (releases.hashicorp.com, `darwin_amd64`), with SHA256 checksums checked against the published `SHA256SUMS`. Both run as single-node dev agents:

```bash
consul agent -dev -client=127.0.0.1 -bind=127.0.0.1 -node=dev-mac
nomad agent -dev -bind=127.0.0.1 -network-interface=lo0 -consul-address=127.0.0.1:8500
```

Nomad's Docker driver uses `/var/run/docker.sock`, which OrbStack links to its Docker engine, so no extra driver configuration is needed. `nomad node status -verbose` reported `driver.docker.version = 26.1.4` and `consul.version = 2.1.1`.

### Job design

| Requirement | Implementation |
|---|---|
| Service job, one group, one Docker task | `type = "service"`, group `web`, task `nginx` with `driver = "docker"` |
| Image from GHCR by tag, parameterised | `image = "${var.image_repo}:${var.image_tag}"`. `image_tag` defaults to the SHA published from `main`, and `latest` or an empty value is rejected |
| 100 MHz CPU, 64 MB memory | `resources { cpu = 100, memory = 64 }`. Observed usage is about 3.8 MiB, so no deviation is needed |
| Dynamic port `http` → 8080 | `network { port "http" { to = 8080 } }` |
| Consul service and HTTP check | Service `nginx-app`, check `GET /healthz` with `interval = "10s"` and `timeout = "2s"` |
| Rolling update | `max_parallel = 1`, `min_healthy_time = "10s"`, `healthy_deadline = "2m"`, `auto_revert = true`, plus `canary = 1`, `auto_promote = true` and `progress_deadline = "3m"` (see below) |
| Restart policy | 2 attempts in 30m, 15s delay, then `mode = "fail"` to hand over to rescheduling |
| Reschedule policy | Exponential back-off from 30s to 10m, unlimited |
| Graceful shutdown | `shutdown_delay = "5s"`: deregister from Consul before stopping the container |

**Why a canary.** With `count = 1`, a plain rolling update stops the only allocation before starting its replacement. In the first auto-revert test (without a canary), `/healthz` on the running allocation returned `000` as soon as a bad version was submitted. With `canary = 1` and `auto_promote = true`, the new version runs next to the old one, and the old allocation is only stopped after the new one is healthy.

**Why `progress_deadline = "3m"`.** `healthy_deadline` applies to each allocation. A failing allocation is rescheduled, and the *deployment* only fails, triggering `auto_revert`, when `progress_deadline` expires. With the default 10m the revert started after about 10 minutes. With 3m it started after about 3 minutes.

### Commands and observed output

```text
$ nomad job validate nomad/nginx-app.nomad.hcl
Job validation successful

$ nomad job validate -var image_tag=latest nomad/nginx-app.nomad.hcl
:0,0-0: Invalid value for cmd variable; The image_tag must be a commit SHA published by CI, not "latest" or empty.

$ nomad job plan nomad/nginx-app.nomad.hcl          # first submission
+ Job: "nginx-app"
+ Task Group: "web" (1 create)
  + Task: "nginx" (forces create)

Scheduler dry-run:
- All tasks successfully allocated.

$ nomad job run nomad/nginx-app.nomad.hcl           # first submission (excerpt)
==> 2026-12-23T15:38:35+02:00: Monitoring evaluation "4dd96395"
    2026-12-23T15:38:35+02:00: Allocation "26549ef6" created: node "db92f4fd", group "web"
==> 2026-12-23T15:38:35+02:00: Monitoring deployment "aad082d5"
2026-12-23T15:38:54+02:00
ID          = aad082d5
Job ID      = nginx-app
Job Version = 0
Status      = successful
Description = Deployment completed successfully

Deployed
Task Group  Auto Revert  Desired  Placed  Healthy  Unhealthy  Progress Deadline
web         true         1        1       1        0          2026-12-23T15:48:53+02:00
```

Final state after the update-policy change and the auto-revert test:

```text
$ nomad job status nginx-app
ID            = nginx-app
Type          = service
Status        = running

Latest Deployment
ID          = 4637888d
Status      = successful
Description = Deployment completed successfully

Deployed
Task Group  Auto Revert  Desired  Placed  Healthy  Unhealthy  Progress Deadline
web         true         1        1       1        0          2026-12-23T18:06:01+02:00

Allocations
ID        Node ID   Task Group  Version  Desired  Status   Created     Modified
955e5a34  db92f4fd  web         4        stop     failed   6m1s ago    4m24s ago
7239c4cc  db92f4fd  web         4        stop     failed   7m24s ago   6m1s ago
4eb2fb19  db92f4fd  web         5        run      running  56m35s ago  4m12s ago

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

A tag that does not exist in GHCR was deployed while `/healthz` on the running allocation was polled every 5 seconds:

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

Version 4 (the bad tag) never became healthy. The deployment failed at the progress deadline, Nomad rolled back to version 3 (creating version 5), and the original allocation served traffic throughout.

## Log aggregation (Loki, Promtail, Grafana)

Full details, including the label set, all queries with their results and the problems hit along the way, are in [`monitoring/loki_setup.md`](monitoring/loki_setup.md).

| Component | Image | Role |
|---|---|---|
| Loki | `grafana/loki:3.6.24` | Stores logs, on `127.0.0.1:3100` |
| Promtail | `grafana/promtail:3.6.11` | Finds the Nomad nginx container through the Docker API (label `service=nginx-app`) and ships its stdout/stderr |
| Grafana | `grafana/grafana:13.4.1` | Explore UI on `127.0.0.1:3000`, with the Loki data source provisioned from the compose file |

```bash
docker compose -f monitoring/docker-compose.yaml up -d
curl -s http://127.0.0.1:3100/ready    # prints "ready" (about 15 s after start)
```

Labels on every stream: `job`, `container`, `nomad_alloc_id`, `service`, `stream` and `log_type` (`access` for nginx JSON lines, `other` for entrypoint output).

Query that isolates non-200 responses:

```logql
{job="nginx-app", log_type="access"} | json | status != 200
```

Observed in Grafana Explore on 2026-12-27, after sending 13 requests that returned 200, four that returned 404 and one that returned 405 (`line_format` added for readability):

![Grafana Explore showing the 5 non-200 NGINX requests](docs/screenshots/grafana-explore-non200.png)

Grafana has anonymous admin access and no login form, so no password is committed. This is acceptable only because both ports are bound to `127.0.0.1`.

## Progress

- [x] Phase 1: Repository initialization
- [x] Phase 2: NGINX application and Docker
- [x] Phase 3: Linux shell scripting
- [x] Phase 4: GitHub Actions CI/CD
- [x] Phase 5: Nomad deployment
- [x] Phase 6: Loki log aggregation
- [ ] Phase 7: Documentation
- [ ] Phase 8: Pull request and release
