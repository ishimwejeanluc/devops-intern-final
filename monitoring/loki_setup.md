# Loki log aggregation setup

Ships the NGINX application's logs into Grafana Loki and queries them with LogQL.

```
Nomad task "nginx" (Docker container, label service=nginx-app)
   │ stdout/stderr
   ▼
Docker engine (json-file logs) ──Docker API──► Promtail 3.6.11 ──push──► Loki 3.6.24 ◄──query── Grafana 13.4.1
```

| File | Purpose |
|---|---|
| `docker-compose.yaml` | Runs Loki, Promtail and Grafana. Provisions the Loki data source in Grafana |
| `loki-config.yaml` | Single-process Loki with filesystem storage, TSDB index and 7-day retention |
| `promtail-config.yaml` | Docker service discovery, relabelling to `job`/`container`/`nomad_alloc_id`/`service`/`stream`, and the `log_type` pipeline stage |

## Versions

| Component | Image | Why this version |
|---|---|---|
| Loki | `grafana/loki:3.6.24` | Latest patch of the 3.6 line, the same release line as the last Promtail. Loki 3.7.11 exists, but keeping both on 3.6 avoids mixing release lines |
| Promtail | `grafana/promtail:3.6.11` | The last Promtail release (May 2026). Promtail is deprecated in favour of Grafana Alloy, but the assessment requires Promtail |
| Grafana | `grafana/grafana:13.4.1` | Current release |

## How the stack was started

Prerequisite: the Nomad job from Phase 5 is running, so the `nginx-app` container exists.

```bash
# validate the configs first
docker run --rm -v "$PWD/monitoring/loki-config.yaml:/c.yaml:ro" grafana/loki:3.6.24 -config.file=/c.yaml -verify-config
docker run --rm -v "$PWD/monitoring/promtail-config.yaml:/c.yaml:ro" grafana/promtail:3.6.11 -config.file=/c.yaml -check-syntax
docker compose -f monitoring/docker-compose.yaml config --quiet

# start
docker compose -f monitoring/docker-compose.yaml up -d
```

Observed:

```text
level=info ... msg="config is valid"                      # loki -verify-config
Valid config file! No syntax issues found                 # promtail -check-syntax

$ curl -s http://127.0.0.1:3100/ready
ready
$ curl -s http://127.0.0.1:3000/api/health
{ "database": "ok", "version": "13.4.1", ... }
$ docker compose -f monitoring/docker-compose.yaml logs promtail | grep target
... msg="added Docker target" containerID=85d10e92e2cc...
```

- Grafana: http://127.0.0.1:3000. The Loki data source is provisioned with uid `loki`, so no manual setup is needed.
- Loki API: http://127.0.0.1:3100.
- Both ports are bound to `127.0.0.1` only, because Grafana runs with anonymous admin access for this lab.

## Label set

| Label | Source | Example value |
|---|---|---|
| `job` | Fixed by relabelling | `nginx-app` |
| `container` | `__meta_docker_container_name` without the leading `/` | `nginx-fe44fca6-a2ca-fcfd-bc6f-8f5e89d5874f` |
| `nomad_alloc_id` | Docker label `com.hashicorp.nomad.alloc_id`, set by Nomad's Docker driver | `fe44fca6-a2ca-fcfd-bc6f-8f5e89d5874f` |
| `service` | Docker label `service`, set in the Nomad job (`config { labels { service = "nginx-app" } }`) | `nginx-app` |
| `stream` | `__meta_docker_container_log_stream` | `stdout` |
| `log_type` | Pipeline stage: `access` if the line starts with `{` (JSON access log), otherwise `other` | `access`, `other` |

Loki also adds `service_name` automatically (copied from `service`).

**Promtail only scrapes containers labelled `service=nginx-app`** (a `docker_sd_configs` filter), so Grafana's, Loki's and other containers' logs are not collected.

All labels have low cardinality. Per-request values such as `status`, `uri` and `method` are **not** labels: they are parsed at query time with `| json`, which is the approach Loki recommends.

## What is collected and what is not

- **Collected:** the stdout/stderr of the Nomad-managed Docker container, read through the Docker API (`docker_sd_configs`). The container is found through labels that Nomad sets, which is how `nomad_alloc_id` is attached.
- **Not collected:** Nomad's own allocation log files (`<alloc_dir>/alloc/logs/nginx.stdout.0`), which are written by Nomad's log collector. Reading those would need Promtail to run on the Nomad client with access to the data directory, or as a Nomad sidecar task. That is not implemented here. The two sources contain the same lines; only the collection path differs.

## LogQL queries and results

Traffic generated against the allocation's dynamic port (found through Consul):

```text
GET / -> 200   (x5, then x3 later)
GET /missing-page -> 404
GET /admin -> 404
GET /does-not-exist.html -> 404
POST / -> 405
GET /missing-page -> 404
GET /wp-login.php -> 404
GET /healthz -> 200       # not logged: access_log off for /healthz
```

**1. Isolate NGINX access logs and keep only non-200 responses** (main query, also used for the screenshot):

```logql
{job="nginx-app", log_type="access"} | json | status != 200
```

```text
{"time":"2026-12-23T17:10:22+00:00","remote_addr":"192.168.215.1","method":"GET","uri":"/missing-page","status":404,...}
{"time":"2026-12-23T17:10:22+00:00","remote_addr":"192.168.215.1","method":"GET","uri":"/admin","status":404,...}
{"time":"2026-12-23T17:10:22+00:00","remote_addr":"192.168.215.1","method":"GET","uri":"/does-not-exist.html","status":404,...}
{"time":"2026-12-23T17:10:22+00:00","remote_addr":"192.168.215.1","method":"POST","uri":"/","status":405,...}
{"time":"2026-12-23T17:13:13+00:00","remote_addr":"192.168.215.1","method":"GET","uri":"/missing-page","status":404,...}
{"time":"2026-12-23T17:13:13+00:00","remote_addr":"192.168.215.1","method":"GET","uri":"/wp-login.php","status":404,...}
```

**2. The same query in a compact form:**

```logql
{job="nginx-app", log_type="access"} | json | status != 200 | line_format "{{.method}} {{.uri}} -> {{.status}}"
```

```text
GET /missing-page -> 404
GET /admin -> 404
GET /does-not-exist.html -> 404
POST / -> 405
GET /missing-page -> 404
GET /wp-login.php -> 404
```

**3. Requests per status code** (metric query, last 5 minutes at the time of running):

```logql
sum by (status) (count_over_time({job="nginx-app", log_type="access"} | json [5m]))
```

```text
status=200 => 4
status=404 => 5
status=405 => 1
```

**4. Non-access lines** (container start-up output):

```logql
{job="nginx-app", log_type="other"}
```

```text
/docker-entrypoint.sh: /docker-entrypoint.d/ is not empty, will attempt to perform configuration
/docker-entrypoint.sh: Looking for shell scripts in /docker-entrypoint.d/
...
/docker-entrypoint.sh: Configuration complete; ready for start up
```

## Grafana Explore screenshots

Taken on 2026-12-27 after the stack was restarted and fresh traffic was sent: 13 requests returned 200, four returned 404 (`/missing`, `/admin`, `/nope.html`, `/does-not-exist`) and one returned 405 (`POST /`). Grafana shows exactly the 5 non-200 lines. The common labels row shows `container`, `job=nginx-app` and 8 more labels, including `nomad_alloc_id` and `service`.

Query 1, with `line_format` to render each entry as an access-log line:

```logql
{job="nginx-app", log_type="access"} | json | status != 200 | line_format `{{.remote_addr}} - - [{{.time}}] "{{.method}} {{.uri}}" {{.status}} {{.body_bytes_sent}} "{{.http_user_agent}}"`
```

![Grafana Explore: non-200 NGINX requests rendered as access-log lines](../docs/screenshots/grafana-explore-non200.png)

The same 5 lines without `line_format`, showing the raw JSON fields that `| json` parses:

![Grafana Explore: non-200 NGINX requests as raw JSON](../docs/screenshots/grafana-explore-non200-json.png)

## Problems hit and how they were resolved

1. **`JSONParserErr` in metric queries.** The first version had no `log_type` label. `sum by (status) (count_over_time({job="nginx-app"} | json [30m]))` failed with:

   ```text
   pipeline error: 'JSONParserErr' for series: '{__error__="JSONParserErr", __error_details__="Value looks like object, but can't find closing '}' symbol", ...}'
   ```

   *Cause:* the base image's entrypoint script prints 8 plain-text start-up lines on stdout, the same stream as the JSON access log. Log queries hid this, because failed lines never matched `status != 200`, but metric queries abort on parser errors.

   *Fix:* a Promtail `match` stage labels lines starting with `{` as `log_type="access"` and the rest as `log_type="other"`. Queries select `log_type="access"` before `| json`. The unlabelled query above still fails, while the labelled one succeeds.

2. **Grafana appeared not to start.** `curl http://127.0.0.1:3000/api/health` returned nothing for about 2 minutes after `docker compose up -d`. The Grafana logs showed it was creating and migrating its database on first start, after which `HTTP Server Listen` appeared and the health check returned `"database": "ok"`. No change was needed; later starts reuse the `grafana-data` volume.

3. **No shell in the Loki image.** I wanted a Compose `healthcheck` with `wget`, but inspecting the image first with `docker run --rm --entrypoint sh grafana/loki:3.6.24` failed with `exec: "sh": executable file not found in $PATH`, because the image is distroless. So no in-container healthcheck was added. Readiness is checked from the host (`curl http://127.0.0.1:3100/ready`), and Promtail retries pushes until Loki is up.

4. **Some lines appear twice.** After Promtail was restarted to apply the `log_type` stage, and the task was restarted, the 17:10 requests also appear under `log_type="access"`, while their original copies (without `log_type`) remain. Promtail most likely re-read the container's log history after the restart, but the exact cause was not investigated. It does not affect queries that select `log_type="access"`.
