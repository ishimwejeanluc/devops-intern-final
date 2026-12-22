# devops-intern-final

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

## NGINX application and Docker image

| File | Purpose |
|---|---|
| `app/index.html` | Static page showing name, assessment date and build identifier |
| `app/nginx.conf` | Main NGINX config: port 8080, `/healthz`, JSON access logs, non-root paths |
| `Dockerfile` | Image based on pinned `nginx:1.30.9-alpine-slim` |
| `.dockerignore` | Limits the build context to `Dockerfile` and `app/` |

Key decisions:

- **Pinned stable base image.** `nginx:1.30.9-alpine-slim` (NGINX stable branch, Alpine, slim variant). The final image is **18.8 MB**, well under the 60 MB limit.
- **Non-root.** The container runs as `nginx` (UID 101), set with `USER 101:101`. The config therefore drops the `user` directive, listens on unprivileged port **8080**, and keeps the PID file and temp paths in `/tmp`.
- **Build identifier.** `ARG BUILD_SHA` (default `dev`) replaces the `__BUILD_SHA__` placeholder in the page. It is also recorded as the `org.opencontainers.image.revision` label.
- **Health.** `GET /healthz` returns `200 ok`. Its access logging is off so that probes do not flood the logs. A Docker `HEALTHCHECK` calls it with busybox `wget`.
- **Logs.** Access logs are written as one JSON object per request to stdout, ready for Loki's `| json` parser.

Build and run locally:

```bash
docker build --build-arg BUILD_SHA="$(git rev-parse HEAD)" -t devops-intern-final:local .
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

### Why bash and not `/bin/sh`

Both scripts start with `#!/usr/bin/env bash` and `set -euo pipefail`. `pipefail` was only added to POSIX in the 2024 edition, and many `/bin/sh` implementations do not support it yet. I tested this locally:

```text
ubuntu:24.04   dash 0.5.12-6ubuntu5   sh: pipefail FAILS (sh: 1: set: Illegal option -o pipefail)
alpine:3.22    BusyBox v1.37.0        sh: pipefail OK
```

Ubuntu 24.04 is the GitHub Actions runner OS, so a `#!/bin/sh` script with `set -euo pipefail` would crash there on line 2. The scripts therefore target bash, which is available on the runner and on macOS. They mostly use POSIX-style syntax, but they are **not** claimed to be portable POSIX `sh`.

### Verification

```bash
shellcheck --severity=style scripts/*.sh    # ShellCheck 0.12.0: no findings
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

## Progress

- [x] Phase 1: Repository initialization
- [x] Phase 2: NGINX application and Docker
- [x] Phase 3: Linux shell scripting
- [ ] Phase 4: GitHub Actions CI/CD
- [ ] Phase 5: Nomad deployment
- [ ] Phase 6: Loki log aggregation
- [ ] Phase 7: Documentation
- [ ] Phase 8: Pull request and release
