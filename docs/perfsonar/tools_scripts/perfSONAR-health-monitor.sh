#!/usr/bin/env bash
set -euo pipefail

# perfSONAR-health-monitor.sh
# ----------------------------
# Watches the health of the perfsonar-testpoint container and restarts the
# systemd service when the container is marked 'unhealthy'.
#
# Designed to run every 5 minutes via the perfsonar-health-monitor.timer
# systemd timer.  Works in conjunction with the compose-file healthcheck:
#
#   healthcheck:
#     test: ["CMD-SHELL", "pscheduler troubleshoot --quick || exit 1"]
#     interval: 60s
#     timeout: 30s
#     retries: 3
#     start_period: 120s
#
# The container healthcheck marks the container 'unhealthy' after 3
# consecutive failures (~3 minutes).  This watchdog then restarts the
# systemd service to trigger a full container recreation.
#
# Typical recovery time from service failure to restart:
#   ~3 min (3 failed health checks) + ≤5 min (next monitor run) ≈ ≤8 minutes
#
# Metrics: if the node_exporter textfile directory exists
# (/opt/perfsonar-tp/state/node-exporter, mounted into the testpoint by
# install-systemd-units.sh >= 1.10.0; override with PERFSONAR_TP_DIR), writes
# health.prom there: last run, container status seen, restarts in the rate
# window, and whether the last run wanted to restart but was rate-limited (the
# ALERT that before only reached the host log file).
#
# Version: 1.2.0 - 2026-11-28
#   - Write health.prom (node_exporter textfile collector).
# Version: 1.1.0 - 2026-10-09
#   - Rate-limit restarts: at most MAX_RESTARTS (default 3) within
#     RESTART_WINDOW seconds (default 3600). A problem a restart cannot fix
#     (e.g. the host has no DNS or NTP) would otherwise restart the testpoint
#     every few minutes and disrupt its measurements. When the limit is hit
#     the monitor logs an ALERT with what to check instead.
#   - Log the output of the last failed health check before restarting.
#   - Works with the health check that install-systemd-units.sh >= 1.5.0 adds
#     to the systemd unit (--health-cmd), as well as with the compose files.
# Version: 1.0.0 - 2026-02-26
# Author: OSG perfSONAR deployment tools
# Acknowledgements: Supported by IRIS-HEP and OSG-LHC

VERSION="1.2.0"
CONTAINER="perfsonar-testpoint"
SERVICE="perfsonar-testpoint.service"
LOGFILE="/var/log/perfsonar-health-monitor.log"
STATE_DIR="/var/lib/perfsonar-health-monitor"
STATE_FILE="$STATE_DIR/restarts"       # one epoch timestamp per restart
MAX_RESTARTS="${MAX_RESTARTS:-3}"
RESTART_WINDOW="${RESTART_WINDOW:-3600}"
TEXTFILE_DIR="${PERFSONAR_TP_DIR:-/opt/perfsonar-tp}/state/node-exporter"
RATE_LIMITED=0

log() { echo "$(date -Iseconds) [health-monitor v${VERSION}] $*" | tee -a "$LOGFILE"; }

if [[ $EUID -ne 0 ]]; then
    echo "ERROR: must run as root" >&2
    exit 1
fi

log "=== Health monitor check started ==="

# Restart the service unless the rate limit has been reached.
# $1 = reason (logged)
restart_service() {
    local reason="$1" now recent=0 t
    now=$(date +%s)
    mkdir -p "$STATE_DIR"
    touch "$STATE_FILE"
    # Keep only restarts inside the window
    local kept=()
    while IFS= read -r t; do
        [[ "$t" =~ ^[0-9]+$ ]] || continue
        if (( now - t < RESTART_WINDOW )); then
            kept+=("$t")
        fi
    done < "$STATE_FILE"
    recent=${#kept[@]}
    printf '%s\n' "${kept[@]:-}" | grep -E '^[0-9]+$' > "$STATE_FILE" || true

    if (( recent >= MAX_RESTARTS )); then
        log "ALERT: $reason, but $recent restarts already happened in the last $((RESTART_WINDOW / 60)) min — NOT restarting again."
        log "       A restart is not fixing this. Check: podman exec $CONTAINER pscheduler troubleshoot --quick,"
        log "       host DNS (cat /etc/resolv.conf), time sync (chronyc tracking), journalctl -u $SERVICE"
        RATE_LIMITED=1
        return 0
    fi

    log "ALERT: $reason — restarting $SERVICE (restart $((recent + 1)) of max $MAX_RESTARTS per $((RESTART_WINDOW / 60)) min)"
    if systemctl restart "$SERVICE"; then
        echo "$now" >> "$STATE_FILE"
        log "Restarted $SERVICE successfully"
    else
        log "ERROR: failed to restart $SERVICE (exit $?)"
    fi
}

# Retrieve the container's current health status from podman.
# Possible values: healthy | unhealthy | starting | (empty if no healthcheck)
health_status=$(podman inspect "$CONTAINER" \
    --format '{{if .State.Health}}{{.State.Health.Status}}{{else}}no-healthcheck{{end}}' \
    2>/dev/null || echo "missing")

case "$health_status" in

    healthy)
        log "Container $CONTAINER is healthy — no action needed"
        ;;

    unhealthy)
        last_output=$(podman inspect "$CONTAINER" \
            --format '{{range .State.Health.Log}}{{.Output}}{{end}}' 2>/dev/null | tail -n 5 || true)
        if [[ -n "$last_output" ]]; then
            log "Last health check output:"
            while IFS= read -r line; do log "  | $line"; done <<< "$last_output"
        fi
        restart_service "Container $CONTAINER is unhealthy"
        ;;

    starting)
        log "Container $CONTAINER health check is within start_period — no action"
        ;;

    no-healthcheck)
        # Container is running but has no healthcheck configured.
        log "Container $CONTAINER has no healthcheck defined — skipping"
        log "  (regenerate the unit: install-systemd-units.sh --force, or update-perfsonar-deployment.sh --apply)"
        ;;

    missing | "")
        # podman inspect returned nothing: container doesn't exist.
        # Only restart if the managing service believes it should be running.
        if systemctl is-active "$SERVICE" &>/dev/null; then
            restart_service "Container $CONTAINER not found but $SERVICE is active"
        else
            log "Container $CONTAINER not running and $SERVICE is inactive — no action"
        fi
        ;;

    *)
        log "WARNING: Unknown health status '$health_status' for $CONTAINER — no action taken"
        ;;

esac

# ── Metrics (node_exporter textfile collector) ─────────────────────────────────
write_metrics() {
    [[ -d "$TEXTFILE_DIR" ]] || return 0
    local now recent=0 t tmp s
    now=$(date +%s)
    if [[ -f "$STATE_FILE" ]]; then
        while IFS= read -r t; do
            [[ "$t" =~ ^[0-9]+$ ]] && (( now - t < RESTART_WINDOW )) && recent=$((recent + 1))
        done < "$STATE_FILE"
    fi
    tmp=$(mktemp "$TEXTFILE_DIR/.health.prom.XXXXXX") || return 0
    {
        echo "# HELP perfsonar_tp_health_monitor_last_run_timestamp_seconds When perfsonar-health-monitor.sh last ran."
        echo "# TYPE perfsonar_tp_health_monitor_last_run_timestamp_seconds gauge"
        echo "perfsonar_tp_health_monitor_last_run_timestamp_seconds $now"
        echo "# HELP perfsonar_tp_health_monitor_status Container status the health monitor saw (1 for the current one)."
        echo "# TYPE perfsonar_tp_health_monitor_status gauge"
        for s in healthy unhealthy starting no-healthcheck missing; do
            echo "perfsonar_tp_health_monitor_status{status=\"$s\"} $([[ "${health_status:-missing}" == "$s" ]] && echo 1 || echo 0)"
        done
        echo "# HELP perfsonar_tp_health_monitor_restarts Restarts by the health monitor within the rate-limit window."
        echo "# TYPE perfsonar_tp_health_monitor_restarts gauge"
        echo "perfsonar_tp_health_monitor_restarts $recent"
        echo "# HELP perfsonar_tp_health_monitor_window_seconds Rate-limit window (at most max_restarts per window)."
        echo "# TYPE perfsonar_tp_health_monitor_window_seconds gauge"
        echo "perfsonar_tp_health_monitor_window_seconds $RESTART_WINDOW"
        echo "# HELP perfsonar_tp_health_monitor_max_restarts Restart limit per window."
        echo "# TYPE perfsonar_tp_health_monitor_max_restarts gauge"
        echo "perfsonar_tp_health_monitor_max_restarts $MAX_RESTARTS"
        echo "# HELP perfsonar_tp_health_monitor_rate_limited 1 if the last run needed a restart but the limit was reached (ALERT)."
        echo "# TYPE perfsonar_tp_health_monitor_rate_limited gauge"
        echo "perfsonar_tp_health_monitor_rate_limited $RATE_LIMITED"
    } > "$tmp"
    chmod 0644 "$tmp"
    mv -f "$tmp" "$TEXTFILE_DIR/health.prom"
}
write_metrics || log "WARNING: could not write $TEXTFILE_DIR/health.prom"

log "=== Health monitor check complete ==="
