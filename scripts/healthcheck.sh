#!/usr/bin/env bash
#
# healthcheck.sh - check that a URL answers with HTTP 200.
#
# Usage: scripts/healthcheck.sh [URL]
#        URL defaults to http://localhost:8080
#        Example: scripts/healthcheck.sh http://localhost:8080/healthz
#
# Exit codes:
#   0  healthy: HTTP 200
#   1  unhealthy: the server answered with a status other than 200
#   2  unreachable: connection refused, DNS failure, timeout, TLS error...
#   3  usage error or missing dependency (curl)
#
# Environment:
#   HEALTHCHECK_TIMEOUT  seconds before the request is abandoned (default 5)
#
# Shell note: the script body uses only POSIX sh features (checked with
# "shellcheck --shell=sh"). The interpreter is bash because
# "set -o pipefail", only standardised in POSIX.1-2024, is still rejected
# by some /bin/sh implementations (e.g. dash 0.5.12 on Ubuntu 24.04).

set -euo pipefail

readonly DEFAULT_URL="http://localhost:8080"
readonly TIMEOUT="${HEALTHCHECK_TIMEOUT:-5}"

log() {
    printf '[%s] %s\n' "$(date -u +"%Y-%m-%dT%H:%M:%SZ")" "$*"
}

err() {
    log "$*" >&2
}

usage() {
    echo "Usage: $(basename "$0") [URL]   (default: ${DEFAULT_URL})"
}

if [ "$#" -gt 1 ]; then
    usage >&2
    exit 3
fi

case "${1:-}" in
    -h | --help)
        usage
        exit 0
        ;;
esac

url="${1:-$DEFAULT_URL}"

case "$url" in
    http://* | https://*) ;;
    *)
        err "ERROR: URL must start with http:// or https:// (got: ${url})"
        exit 3
        ;;
esac

if ! command -v curl >/dev/null 2>&1; then
    err "ERROR: curl is required but not installed"
    exit 3
fi

log "Checking ${url} (timeout ${TIMEOUT}s)"

# -s silent, -S still print curl's own error to stderr, -o discard body,
# -w print status and time to stdout (captured below).
# "|| curl_rc=$?" records a failure without letting "set -e" abort the script.
curl_rc=0
result=$(curl -sS -o /dev/null --max-time "$TIMEOUT" \
    -w '%{http_code} %{time_total}' "$url") || curl_rc=$?

if [ "$curl_rc" -ne 0 ]; then
    err "UNREACHABLE: curl exit code ${curl_rc} (see curl error above)"
    exit 2
fi

status="${result%% *}"
elapsed="${result##* }"

if [ "$status" = "200" ]; then
    log "HEALTHY: HTTP ${status} in ${elapsed}s"
    exit 0
fi

err "UNHEALTHY: HTTP ${status} in ${elapsed}s (expected 200)"
exit 1
