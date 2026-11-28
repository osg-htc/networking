#!/usr/bin/env bash
# perfSONAR-host-metrics.sh
# -------------------------
# Writes host state that the testpoint container cannot see into a
# Prometheus textfile (host.prom) for node_exporter in the container, so that
# central monitoring (psetf, site CheckMK, ...) gets it from
# https://<host>/node_exporter/metrics behind the same exporter ACL:
#
#   - testpoint container: running, health status, start time, and the image
#     it runs (tag, local image ID, registry digest);
#   - host time sync: chrony tracking (stratum, offsets, leap status,
#     reference) and whether ptp4l / phc2sys / chronyd are active;
#   - host services: perfsonar-testpoint, flowd-go, and the perfSONAR timers
#     (auto-update, health monitor, certbot, this one);
#   - flowd-go SciTags experiment and activity IDs;
#   - Let's Encrypt certificate expiry (every /etc/letsencrypt/live/*/cert.pem);
#   - helper script versions in tools_scripts.
#
# The directory is $INSTALL_DIR/state/node-exporter, which
# install-systemd-units.sh (>= 1.10.0) bind-mounts at
# /var/lib/prometheus/node-exporter in the container. Without that directory
# the script does nothing. perfsonar-auto-update.sh and
# perfsonar-health-monitor.sh write their own files there (autoupdate.prom,
# health.prom).
#
# Usage:
#   Run as root, normally every minute from perfsonar-host-metrics.timer
#   (installed by install-systemd-units.sh). Options:
#     --install-dir PATH   default /opt/perfsonar-tp (or PERFSONAR_TP_DIR)
#     --stdout             print the metrics instead of writing the file
#
# Version: 1.0.1 - 2026-11-28
#   - perfsonar_tp_container_image_info: "digest" is the registry index
#     (multi-arch) digest, as the registry and promote-tag.yml show it; the
#     platform manifest digest is in "manifest_digest". podman lists both
#     among RepoDigests in no fixed order, so 1.0.0 reported either.
# Version: 1.0.0 - 2026-11-28
# Author: OSG perfSONAR deployment tools
# Acknowledgements: Supported by IRIS-HEP and OSG-LHC

set -uo pipefail

VERSION="1.0.1"
INSTALL_DIR="${PERFSONAR_TP_DIR:-/opt/perfsonar-tp}"
CONTAINER="perfsonar-testpoint"
STDOUT=false

while [[ $# -gt 0 ]]; do
    case "$1" in
        --install-dir) INSTALL_DIR="$2"; shift 2 ;;
        --stdout) STDOUT=true; shift ;;
        --version) echo "$VERSION"; exit 0 ;;
        -h|--help) sed -n '2,/^# Version:/p' "$0" | sed 's/^# \{0,1\}//'; exit 0 ;;
        *) echo "Unknown option: $1" >&2; exit 2 ;;
    esac
done

TEXTFILE_DIR="$INSTALL_DIR/state/node-exporter"
OUT="$TEXTFILE_DIR/host.prom"

if [[ "$STDOUT" != true && ! -d "$TEXTFILE_DIR" ]]; then
    exit 0   # this host's unit has no textfile mount; nothing to feed
fi

# Prometheus label value escaping: backslash, double quote, newline.
esc() { printf '%s' "$1" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g' | tr '\n' ' '; }

declare -A HELP_DONE=()
# metric NAME TYPE HELP VALUE [LABELS]
metric() {
    local name=$1 type=$2 help=$3 value=$4 labels=${5:-}
    if [[ -z "${HELP_DONE[$name]:-}" ]]; then
        echo "# HELP $name $help"
        echo "# TYPE $name $type"
        HELP_DONE[$name]=1
    fi
    if [[ -n "$labels" ]]; then echo "$name{$labels} $value"; else echo "$name $value"; fi
}

container_metrics() {
    local running=0 health="" started="" image="" image_id="" digest="" manifest="" st
    if podman container exists "$CONTAINER" 2>/dev/null; then
        st=$(podman inspect "$CONTAINER" --format \
            '{{.State.Running}}|{{if .State.Health}}{{.State.Health.Status}}{{end}}|{{.State.StartedAt.Unix}}|{{.ImageName}}|{{.Image}}' 2>/dev/null || true)
        IFS='|' read -r running health started image image_id <<<"$st"
        [[ "$running" == true ]] && running=1 || running=0
        if [[ -n "$image_id" ]]; then
            # .Digest is the digest podman pulled by: for a multi-arch tag, the
            # index digest. RepoDigests also lists the platform manifest digest.
            digest=$(podman image inspect "$image_id" --format '{{.Digest}}' 2>/dev/null)
            manifest=$(podman image inspect "$image_id" --format '{{range .RepoDigests}}{{println .}}{{end}}' 2>/dev/null \
                     | grep -F "${image%:*}@" | sed 's/.*@//' | grep -vxF "${digest:-none}" | head -n1)
            [[ -n "$manifest" ]] || manifest=$digest
        fi
    fi
    metric perfsonar_tp_container_running gauge "1 if the perfsonar-testpoint container is running." "$running"
    if [[ -n "$health" ]]; then
        local s
        for s in healthy unhealthy starting; do
            metric perfsonar_tp_container_health gauge "Container health check status (1 for the current status)." \
                "$([[ "$health" == "$s" ]] && echo 1 || echo 0)" "status=\"$s\""
        done
    fi
    if [[ "$running" == 1 && "$started" =~ ^[0-9]+$ ]]; then
        metric perfsonar_tp_container_start_time_seconds gauge "When the perfsonar-testpoint container started." "$started"
    fi
    if [[ -n "$image" ]]; then
        metric perfsonar_tp_container_image_info gauge "Image the perfsonar-testpoint container runs: tag, local image ID, registry index digest, platform manifest digest." 1 \
            "image=\"$(esc "$image")\",image_id=\"$(esc "sha256:${image_id#sha256:}")\",digest=\"$(esc "$digest")\",manifest_digest=\"$(esc "$manifest")\""
    fi
}

chrony_metrics() {
    local line
    command -v chronyc >/dev/null 2>&1 || return 0
    line=$(chronyc -c tracking 2>/dev/null | head -n1)
    if [[ -z "$line" ]]; then
        metric perfsonar_tp_chrony_up gauge "1 if chronyc tracking answered." 0
        return 0
    fi
    # refid,refname,stratum,reftime,system_offset,last_offset,rms_offset,freq,
    # resid_freq,skew,root_delay,root_dispersion,update_interval,leap_status
    local f
    IFS=',' read -r -a f <<<"$line"
    metric perfsonar_tp_chrony_up gauge "1 if chronyc tracking answered." 1
    metric perfsonar_tp_chrony_reference_info gauge "chrony's current reference (PHC0 = PTP hardware clock)." 1 \
        "refid=\"$(esc "${f[0]}")\",name=\"$(esc "${f[1]}")\""
    metric perfsonar_tp_chrony_stratum gauge "chrony stratum (16 = unsynchronised)." "${f[2]}"
    metric perfsonar_tp_chrony_system_offset_seconds gauge "chrony: system clock offset from true time (chronyc tracking 'System time')." "${f[4]}"
    metric perfsonar_tp_chrony_last_offset_seconds gauge "chrony: offset at the last clock update." "${f[5]}"
    metric perfsonar_tp_chrony_rms_offset_seconds gauge "chrony: long-term average offset." "${f[6]}"
    metric perfsonar_tp_chrony_root_delay_seconds gauge "chrony: root delay." "${f[10]}"
    metric perfsonar_tp_chrony_root_dispersion_seconds gauge "chrony: root dispersion." "${f[11]}"
    metric perfsonar_tp_chrony_synchronized gauge "1 if chrony's leap status is Normal and stratum < 16." \
        "$([[ "${f[13]}" == Normal && "${f[2]}" -lt 16 ]] && echo 1 || echo 0)"
}

service_metrics() {
    local u state
    # Fixed units, reported if they exist on this host.
    local units=(chronyd.service ptp4l.service phc2sys.service flowd-go.service
                 perfsonar-testpoint.service perfsonar-auto-update.timer
                 perfsonar-health-monitor.timer perfsonar-certbot.timer perfsonar-host-metrics.timer)
    # Plus instance units (ptp4l@eth0.service, phc2sys@..., timemaster).
    mapfile -t -O "${#units[@]}" units < <(systemctl list-units --all --plain --no-legend \
        'ptp4l@*' 'phc2sys@*' 'timemaster*' 2>/dev/null | awk '{print $1}')
    for u in "${units[@]}"; do
        [[ -n "$u" ]] || continue
        [[ "$(systemctl show -p LoadState --value "$u" 2>/dev/null)" == loaded ]] || continue
        state=$(systemctl is-active "$u" 2>/dev/null)
        metric perfsonar_tp_host_unit_active gauge "1 if this host systemd unit is active (timers: waiting)." \
            "$([[ "$state" == active ]] && echo 1 || echo 0)" "unit=\"$(esc "$u")\""
    done
}

flowd_metrics() {
    local conf=/etc/flowd-go/conf.yaml exp act
    [[ -r "$conf" ]] || return 0
    exp=$(sed -n 's/^[[:space:]]*experimentId:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$conf" | head -n1)
    act=$(sed -n 's/^[[:space:]]*activityId:[[:space:]]*\([0-9][0-9]*\).*/\1/p' "$conf" | head -n1)
    metric perfsonar_tp_flowd_go_info gauge "flowd-go (SciTags) configuration: experiment and activity IDs." 1 \
        "experiment_id=\"$(esc "$exp")\",activity_id=\"$(esc "$act")\""
}

cert_metrics() {
    local c name end ts
    for c in /etc/letsencrypt/live/*/cert.pem; do
        [[ -r "$c" ]] || continue
        name=$(basename "$(dirname "$c")")
        end=$(openssl x509 -in "$c" -noout -enddate 2>/dev/null | cut -d= -f2)
        ts=$(date -d "$end" +%s 2>/dev/null) || continue
        metric perfsonar_tp_certificate_expiry_timestamp_seconds gauge "Expiry of the Let's Encrypt certificate on the host." "$ts" \
            "name=\"$(esc "$name")\""
    done
}

script_metrics() {
    local f v
    for f in "$INSTALL_DIR"/tools_scripts/*.sh; do
        [[ -f "$f" ]] || continue
        v=$(grep -m1 -oE '^(SCRIPT_)?VERSION="?[0-9]+\.[0-9]+(\.[0-9]+)?' "$f" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?$')
        [[ -n "$v" ]] || v=$(grep -m1 -oE '^#[[:space:]]*Version:[[:space:]]*v?[0-9]+\.[0-9]+(\.[0-9]+)?' "$f" | grep -oE '[0-9]+\.[0-9]+(\.[0-9]+)?$')
        [[ -n "$v" ]] || continue
        metric perfsonar_tp_tools_script_info gauge "Version of a helper script in tools_scripts." 1 \
            "script=\"$(esc "$(basename "$f")")\",version=\"$(esc "$v")\""
    done
}

generate() {
    metric perfsonar_tp_host_metrics_info gauge "perfSONAR-host-metrics.sh version." 1 "version=\"$VERSION\""
    container_metrics
    chrony_metrics
    service_metrics
    flowd_metrics
    cert_metrics
    script_metrics
    metric perfsonar_tp_host_metrics_last_run_timestamp_seconds gauge "When perfSONAR-host-metrics.sh last wrote host.prom." "$(date +%s)"
}

if [[ "$STDOUT" == true ]]; then
    generate
    exit 0
fi

tmp=$(mktemp "$TEXTFILE_DIR/.host.prom.XXXXXX") || exit 1
trap 'rm -f "$tmp"' EXIT
generate > "$tmp"
chmod 0644 "$tmp"
mv -f "$tmp" "$OUT"
trap - EXIT
