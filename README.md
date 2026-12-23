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
| `k8s/nginx_deployment.yml` | Replaced by the Nomad job `nomad/nginx-app.nomad.hcl` (Phase 5) |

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

## Progress

- [x] Phase 1: Repository initialization
- [x] Phase 2: NGINX application and Docker
- [x] Phase 3: Linux shell scripting
- [x] Phase 4: GitHub Actions CI/CD
- [ ] Phase 5: Nomad deployment
- [ ] Phase 6: Loki log aggregation
- [ ] Phase 7: Documentation
- [ ] Phase 8: Pull request and release
