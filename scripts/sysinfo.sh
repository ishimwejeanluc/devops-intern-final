#!/usr/bin/env bash
#
# sysinfo.sh - print a short system report for troubleshooting.
#
# Shows: current user and effective UID, hostname, kernel release,
# ISO-8601 timestamp, disk usage, memory usage and Docker daemon status.
#
# Shell note: "set -o pipefail" is not available in every /bin/sh
# (e.g. dash 0.5.12, the /bin/sh of Ubuntu 24.04, rejects it), so this
# script targets bash explicitly instead of claiming POSIX sh portability.
#
# Usage: scripts/sysinfo.sh
# Exit codes: 0 = report printed (missing optional tools are reported, not fatal)

set -euo pipefail

section() {
    printf '\n== %s ==\n' "$1"
}

print_memory() {
    if [ -r /proc/meminfo ]; then
        # Linux: values in /proc/meminfo are in kB.
        awk '
            /^MemTotal:/     { total = $2 }
            /^MemAvailable:/ { avail = $2 }
            END {
                used = total - avail
                printf "Total: %.0f MiB  Used: %.0f MiB  Available: %.0f MiB  (%.1f%% used)\n",
                       total / 1024, used / 1024, avail / 1024, used * 100 / total
            }' /proc/meminfo
    elif command -v sysctl >/dev/null 2>&1 && command -v vm_stat >/dev/null 2>&1; then
        # macOS: total from sysctl; free/inactive pages from vm_stat.
        local total_bytes page_size
        total_bytes=$(sysctl -n hw.memsize)
        page_size=$(sysctl -n hw.pagesize)
        vm_stat | awk -v total="$total_bytes" -v page="$page_size" '
            /^Pages free:/     { gsub(/\./, "", $3); free = $3 }
            /^Pages inactive:/ { gsub(/\./, "", $3); inactive = $3 }
            END {
                avail = (free + inactive) * page
                used  = total - avail
                printf "Total: %.0f MiB  Used: %.0f MiB  Available: %.0f MiB  (%.1f%% used)\n",
                       total / 1048576, used / 1048576, avail / 1048576, used * 100 / total
            }'
    else
        echo "Memory information not available on this system"
    fi
}

print_docker_status() {
    if ! command -v docker >/dev/null 2>&1; then
        echo "Docker: not installed"
        return
    fi
    local version
    # "if" keeps a stopped daemon from triggering "set -e".
    if version=$(docker info --format '{{.ServerVersion}}' 2>/dev/null); then
        echo "Docker daemon: running (server version ${version})"
    else
        echo "Docker daemon: NOT running (CLI found at $(command -v docker))"
    fi
}

section "User"
echo "Username:      $(id -un)"
echo "Effective UID: $(id -u)"

section "Host"
echo "Hostname:       $(uname -n)"
echo "Kernel release: $(uname -r)"

section "Date (ISO-8601, UTC)"
date -u +"%Y-%m-%dT%H:%M:%SZ"

section "Disk usage (root filesystem)"
df -h /

section "Memory usage"
print_memory

section "Docker"
print_docker_status
