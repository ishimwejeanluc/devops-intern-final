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

## Progress

- [x] Phase 1: Repository initialization
- [ ] Phase 2: NGINX application and Docker
- [ ] Phase 3: Linux shell scripting
- [ ] Phase 4: GitHub Actions CI/CD
- [ ] Phase 5: Nomad deployment
- [ ] Phase 6: Loki log aggregation
- [ ] Phase 7: Documentation
- [ ] Phase 8: Pull request and release
