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

## Progress

- [x] Phase 1: Repository initialization
- [x] Phase 2: NGINX application and Docker
- [ ] Phase 3: Linux shell scripting
- [ ] Phase 4: GitHub Actions CI/CD
- [ ] Phase 5: Nomad deployment
- [ ] Phase 6: Loki log aggregation
- [ ] Phase 7: Documentation
- [ ] Phase 8: Pull request and release
