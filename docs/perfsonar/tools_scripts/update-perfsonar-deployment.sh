#!/usr/bin/env bash
set -euo pipefail

# update-perfsonar-deployment.sh
# --------------------------------
# Update an existing perfSONAR deployment (container or RPM toolkit) to the
# latest helper scripts, configuration files, and templates.
#
# Version: 1.20.0 - 2026-11-28
# Author: Shawn McKee, University of Michigan
# Acknowledgements: Supported by IRIS-HEP and OSG-LHC
#
# Version: 1.20.0 - 2026-11-28 (with install-systemd-units.sh 1.10.0)
#   - Direct units without the node_exporter textfile directory mount
#     (<base>/state/node-exporter -> /var/lib/prometheus/node-exporter) are
#     stale; --apply regenerates the unit, which also installs
#     perfsonar-host-metrics.timer. node_exporter.defaults (synced in phase 2)
#     now matches the container's unit names and enables the textfile
#     collector, so host state reaches /node_exporter/metrics.
#   - The installed copies of perfsonar-health-monitor.sh and
#     perfsonar-host-metrics.sh in /usr/local/bin are checked against
#     tools_scripts like perfsonar-auto-update.sh (updated with --apply).
# Version: 1.19.0 - 2026-11-28 (with install-systemd-units.sh 1.9.0)
#   - Direct units: with an image that chooses its TLS certificate itself
#     (label feature "tls-auto"), mounts of /var/www/html and of the host's
#     default-ssl.conf, and the entrypoint wrapper, are reported as stale
#     (they hid image files and kept image fixes out). With a "state-dirs"
#     image, a unit that does not persist LS registration and pSConfig state
#     is stale. --apply regenerates the unit, keeping the image it runs.
#   - Let's Encrypt: a long-running certbot sidecar (host Podman socket,
#     label=disable, certbot:latest) is reported; --apply replaces it with
#     perfsonar-certbot.timer. In timer mode podman.socket is not required and
#     no certbot container is expected; the timer and its last result are
#     checked instead. Testpoint restarts no longer restart the certbot unit
#     unless it is the old sidecar.
# Version: 1.18.0 - 2026-11-27
#   - Exporter ACL check. Toolkit: an ACL file written by
#     perfSONAR-configure-exporter-acls.sh older than 0.2.0 covers only
#     /node_exporter/metrics and may carry the AGLT2 IPv6 /50, which blocks
#     the central monitor psetf over IPv6. Reported; with --apply the helper
#     is re-run with the host's own list (the /50 corrected to /48). No ACL
#     file is reported only (the site may have chosen --no-exporter-acls).
#     Container: reports a running image without the OSG exporter ACL
#     (/etc/apache2/conf-enabled/osg-exporter-acl.conf); update the image.
# Version: 1.17.0 - 2026-11-13
#   - Let's Encrypt: compares the certificate Apache actually serves on port
#     443 with the one in /etc/letsencrypt/live. If certbot renewed it but
#     Apache was never reloaded (deploy hook could not run), Apache keeps
#     serving the old certificate until it expires while the file looks
#     valid. Reported; with --apply Apache in the testpoint is reloaded (no
#     restart) and the served certificate is checked again.
# Version: 1.16.0 - 2026-11-11
#   - Apache log rotation check for the running testpoint container: reports,
#     and with --apply fixes in place (no restart), a container whose Apache
#     logrotate lacks copytruncate or whose Apache still writes to
#     access.log.1 (perfSONAR-fix-apache-logrotate.sh).
#   - A compose-wrapper unit without that script as ExecStartPost is patched
#     with --apply, so the fix is re-applied after every start. Only the
#     testpoint-le-auto compose file gets it from the entrypoint wrapper
#     (found on psum01.aglt2.org).
# Version: 1.15.1 - 2026-11-11
#   - Fix endless relaunch loop: 1.14.0 and 1.15.0 changed the header version
#     but left VERSION="1.13.1", so the self-update check after Phase 1 saw a
#     "new" version on every pass and relaunched forever (the script never got
#     past downloading helper scripts; nothing on the host was changed).
#     VERSION now matches the header, and the script relaunches at most once
#     per run whatever the versions say.
# Version: 1.15.0 - 2026-11-11
#   - Compose hosts no longer orphan volumes: 'compose down' leaves the
#     anonymous volumes the testpoint image declares (and 'down -v' removes
#     only named ones), so every restart left a /var/log and a PostgreSQL
#     volume behind. The updater's own restarts now remove the project's
#     containers with 'rm -f -v' first, and a compose-wrapper unit whose
#     ExecStop is a bare 'compose down' is patched with --apply
#     (install-systemd-service.sh >= 1.1.0 writes the same ExecStop).
#   - Orphaned-volume check: report container volumes attached to no
#     container and /var usage, with the command to remove them.
# Version: 1.14.0 - 2026-11-11
#   - Direct units that remove containers without 'podman rm -f -v' are
#     refreshed: every restart or update orphaned the container's /var/log and
#     PostgreSQL volumes until /var filled (psum05.aglt2.org, 44.5 GB).
#     Units still carrying io.containers.autoupdate are refreshed too
#     (install-systemd-units.sh >= 1.7.0 drops that label).
#   - Container auto-update check: refresh a stale
#     /usr/local/bin/perfsonar-auto-update.sh (the compose-era copy pulls
#     images but never restarts anything), and with --apply disable
#     podman-auto-update.timer when no other container uses it (it fails
#     nightly on our containers and duplicates perfsonar-auto-update.timer).
# Version: 1.0.0 - 2026-02-26
#   - Initial release: container-only update support.
# Version: 1.1.0 - 2026-02-26
#   - Add RPM toolkit deployment support (--type toolkit).
#   - Auto-detect deployment type when --type is not specified.
#   - Phase 3 now checks RPM package updates for toolkit deployments.
#   - Phase 4 restarts native perfSONAR services instead of containers.
# Version: 1.2.0 - 2026-02-26
#   - Add automatic SELinux MCS label fix for LE container variants.
#     Certbot's prior :Z volume mounts stamped private MCS categories onto
#     /etc/letsencrypt and /var/www/html, locking out the perfsonar-testpoint
#     container (Apache 403 / connection refused). The script now detects and
#     corrects stale MCS labels (chcon -R -t container_file_t -l s0) with
#     --apply, and immediately restarts Apache inside the running container
#     when possible to restore service without a full container restart.
# Version: 1.3.0 - 2026-02-26
#   - Self-update relaunch: after Phase 1 downloads a newer version of this
#     script, exec() the new version with the original arguments instead of
#     continuing with the old version. This prevents the prior behaviour where
#     bash would read from an overwritten file and crash mid-run with a syntax
#     error on the first line of new content.
# Version: 1.4.0 - 2026-02-26
#   - Detect and patch stale systemd service files missing the /run/dbus and
#     node_exporter.defaults volume mounts. The service unit written by older
#     versions of install-systemd-units.sh omitted these mounts, causing
#     node_exporter to crash-loop on first scrape (cpufreq panic: "slice bounds
#     out of range") and D-Bus metrics to be unavailable. The update script
#     now detects missing mounts, patches the service file, reloads systemd,
#     and restarts the container to apply the fix automatically.
# Version: 1.5.0 - 2026-09-29
#   - Detect perfsonar-testpoint.service units that cannot start because a
#     bind-mount source is missing on the host (podman exit 125, "statfs ...
#     no such file or directory") or that mount the whole host /etc/apache2
#     over the container's Apache config. With --apply the unit is regenerated
#     by install-systemd-units.sh --force (>= 1.4.0), which derives the correct
#     Option A / Option B mounts, and the container is restarted.
# Version: 1.13.1 - 2026-10-13
#   - Direct units without --pids-limit are refreshed: podman's default of
#     2048 processes is too low for a busy testpoint (install-systemd-units.sh
#     >= 1.6.1 sets 8192, as the compose files do).
# Version: 1.13.0 - 2026-10-12
#   - pSConfig enrollment check: warn when the pSConfig agent has no remote
#     (the host then creates no mesh tests of its own; found on
#     psmsu01/psmsu02.aglt2.org). With --apply, enroll with
#     perfSONAR-auto-enroll-psconfig.sh (--local on toolkit hosts).
# Version: 1.12.0 - 2026-10-12
#   - Multi-NIC ARP check (container and toolkit hosts): with two or more
#     interfaces carrying global IPv4 addresses, require arp_ignore >= 1,
#     arp_announce = 2 and loose rp_filter (2). The kernel defaults let every
#     NIC answer ARP for every local address (on psum01.aglt2.org a 25G NIC
#     answered for the 100G test address). With --apply, writes
#     /etc/sysctl.d/90-perfsonar-multinic.conf (same as perfSONAR-pbr-nm.sh
#     >= 1.1.0), applies it and sends gratuitous ARPs. No restart needed.
# Version: 1.11.0 - 2026-10-09
#   - Let's Encrypt checks (found on psmsu01/psum05.aglt2.org), for hosts
#     whose testpoint mounts /etc/letsencrypt, have a certbot unit, or (compose)
#     a certbot service:
#       * direct units: a missing certbot unit (certificates never renewed), or
#         one without --security-opt label=disable (SELinux blocks the deploy
#         hook, so renewed certificates are never loaded) or with
#         Requires=perfsonar-testpoint.service. With --apply the units are
#         regenerated by install-systemd-units.sh --force --with-certbot
#         (>= 1.6.0) and, with --restart, certbot is restarted.
#       * podman.socket must be active (the deploy hook uses its socket);
#         enabled with --apply.
#       * warns when certbot is not running, and when a certificate in
#         /etc/letsencrypt/live is expired or expires within 14 days.
#   - Report-only mode: Phase 4 no longer says "restart not needed" when
#     changes were reported; it says nothing was applied.
# Version: 1.10.1 - 2026-10-09
#   - Report-only mode no longer says "Changes were applied but container was
#     NOT restarted" (seen on psum05.aglt2.org): in report-only and --dry-run
#     mode Phase 4 now says nothing was applied and a restart will be needed.
#     Same fix for toolkit hosts.
#   - Phase 1 says that helper scripts are refreshed in every mode; --apply
#     (and --dry-run) only govern config, compose, unit and resolver changes.
#     --help says the same.
# Version: 1.10.0 - 2026-10-09
#   - Verify restarts: after restarting through systemd the unit must be
#     active and the perfsonar-testpoint container must have a new start
#     time. Previously a failed restart was reported as success because the
#     old container was still running (seen on psum01.aglt2.org).
#   - Compose-managed unit that is not active: run '<compose> down' before
#     starting it, so the existing containers are replaced (systemd does not
#     run ExecStop for a unit that never started).
#   - Check the compose-wrapper unit's ExecStart against the installed
#     podman-compose: options it rejects (e.g. '--shm-size=512m' with
#     podman-compose 1.5.0, which made psum01's unit fail) are reported; with
#     --apply, --shm-size=N is moved into docker-compose.yml as shm_size: N,
#     and the restart is skipped if other rejected options remain.
#   - Compose refresh keeps the current shm_size value and marks volume lines
#     kept from the previous file with a comment. Differences in comments
#     only no longer count as a change (no container restart).
#   - Direct units without --shm-size are refreshed (install-systemd-units.sh
#     >= 1.5.2).
# Version: 1.9.0 - 2026-10-09
#   - Recognise the older compose-wrapper unit (install-systemd-service.sh:
#     ExecStart=podman-compose up -d). On such hosts docker-compose.yml defines
#     the containers (incl. certbot), so the unit is NOT regenerated as a
#     direct 'podman run' unit (that silently dropped Let's Encrypt on
#     psum01.aglt2.org in testing); only direct units get the stale-unit
#     checks. Restarts still go through systemd.
#   - Phase 3 keeps local customisations when refreshing docker-compose.yml:
#     a volume line that is active in the current file but commented out in
#     the template (e.g. the node_exporter.defaults cpufreq workaround) is
#     re-enabled in the new file.
#   - Phase 3 refuses to install a compose file whose bind-mount sources are
#     missing on the host (podman would fail to start), and explains the
#     switch from a whole /etc/apache2 mount to the single default-ssl.conf.
# Version: 1.8.0 - 2026-10-09
#   - Treat a testpoint unit that bind-mounts the host's /run/dbus (breaks the
#     container's own dbus.socket) or has no container health check as stale,
#     and regenerate it with install-systemd-units.sh --force (>= 1.5.0) under
#     --apply. The /run/dbus mount is no longer required or patched in.
# Version: 1.7.0 - 2026-10-08
#   - Check for the parallel A/AAAA DNS query stall (check-perfsonar-dns.sh
#     --check-resolver). With --apply, fix it persistently via NetworkManager
#     (--fix-resolver) and restart the testpoint container (with --restart)
#     so it picks up the new /etc/resolv.conf.
# Version: 1.6.0 - 2026-09-29
#   - Hosts managed by systemd (perfsonar-testpoint.service present, as
#     installed by the orchestrator / install-systemd-units.sh) are now always
#     restarted through systemd. Previously a changed docker-compose.yml made
#     --restart run 'podman-compose down/up', which starts the testpoint
#     without --systemd=always / --cgroupns host (the image runs systemd
#     inside and does not come up correctly that way), competes with the
#     unit for the container name, and leaves the unit to fight it.
#   - After a systemd restart, wait up to 120s for the container to be
#     running and show the service journal if it is not.
#   - Manual-restart hints and the summary print the systemd commands on
#     systemd-managed hosts.
#
# This script is the recommended way to apply bug fixes, new features, and
# configuration improvements from the osg-htc/networking repository to an
# already-deployed perfSONAR host.  It is safe to run repeatedly (idempotent).
#
# Supported deployment types:
#
#   container  — perfSONAR testpoint running via podman-compose / docker-compose
#   toolkit    — perfSONAR toolkit installed from RPM packages (dnf)
#
# What it updates:
#   Phase 1  Helper scripts   → <base>/tools_scripts/
#   Phase 2  Configuration    → <base>/conf/ (container) or /etc/perfsonar/ (toolkit)
#   Phase 3  Compose / RPMs   → docker-compose.yml (container) or dnf update (toolkit)
#   Phase 4  Services         → recreate container (container) or restart services (toolkit)
#   Phase 5  Systemd units    → re-run install-systemd-units.sh (container only)
#
# Usage:
#   update-perfsonar-deployment.sh [OPTIONS]
#
# Options:
#   --base DIR          Base directory (default: auto-detect)
#   --type TYPE         Deployment type: container or toolkit (default: auto-detect)
#   --apply             Apply compose/config/unit/RPM changes (default: report only)
#   --restart           Restart services after updates (implies --apply)
#   --update-systemd    Re-run install-systemd-units.sh (container only)
#   --yes               Skip interactive confirmations
#   --dry-run           Show what would change without modifying anything
#   --version           Show script version
#   --help, -h          Show this help message
#
# Examples:
#   # See what's changed (safe, read-only):
#   update-perfsonar-deployment.sh
#
#   # Apply all updates and restart (container):
#   update-perfsonar-deployment.sh --apply --restart
#
#   # Apply all updates and restart (RPM toolkit):
#   update-perfsonar-deployment.sh --type toolkit --apply --restart
#
#   # Non-interactive full update:
#   update-perfsonar-deployment.sh --apply --restart --yes

VERSION="1.20.0"

# Captured before parse_args so exec-relaunch can pass identical arguments.
ORIGINAL_ARGS=()
PROG_NAME="$(basename "$0")"

BASE_DIR=""
DEPLOY_TYPE=""   # container | toolkit
APPLY=false
RESTART=false
UPDATE_SYSTEMD=false
AUTO_YES=false
DRY_RUN=false

TOOLS_SRC="https://raw.githubusercontent.com/osg-htc/networking/master/docs/perfsonar/tools_scripts"
CHANGES_FOUND=0
SYSTEMD_MANAGED=false
SKIP_RESTART=false   # set when the unit cannot start as-is
UNIT_KIND="none"      # direct (podman run) | compose (podman-compose) | other | none
TESTPOINT_UNIT="/etc/systemd/system/perfsonar-testpoint.service"
CERTBOT_UNIT="/etc/systemd/system/perfsonar-certbot.service"
CERTBOT_TIMER="/etc/systemd/system/perfsonar-certbot.timer"
COMPOSE_CHANGED=false
CONFIG_CHANGED=false
SERVICE_FILE_CHANGED=false
RESOLVER_CHANGED=false
RPM_UPDATES_AVAILABLE=false

# --- Colours (disabled when piped) ----------------------------------------
if [[ -t 1 ]]; then
    C_GREEN='\033[0;32m'
    C_YELLOW='\033[0;33m'
    C_RED='\033[0;31m'
    C_CYAN='\033[1;36m'
    C_RESET='\033[0m'
else
    C_GREEN='' C_YELLOW='' C_RED='' C_CYAN='' C_RESET=''
fi

# --- Helpers ---------------------------------------------------------------
info()  { printf "${C_GREEN}[INFO]${C_RESET} %s\n" "$*"; }
warn()  { printf "${C_YELLOW}[WARN]${C_RESET} %s\n" "$*" >&2; }
error() { printf "${C_RED}[ERROR]${C_RESET} %s\n" "$*" >&2; }
changed() { printf "${C_CYAN}[CHANGED]${C_RESET} %s\n" "$*"; CHANGES_FOUND=1; }
ok()    { printf "${C_GREEN}[OK]${C_RESET} %s\n" "$*"; }

confirm() {
    local msg="$1"
    if [[ "$AUTO_YES" == true ]]; then return 0; fi
    if [[ "$DRY_RUN" == true ]]; then return 0; fi
    echo
    read -r -p "$msg [y/N]: " ans
    case "${ans:-n}" in
        y|Y|yes|YES) return 0 ;;
        *) return 1 ;;
    esac
}

# --- CLI -------------------------------------------------------------------
usage() {
    cat <<'EOF'
Usage: update-perfsonar-deployment.sh [OPTIONS]

Update an existing perfSONAR deployment (container or RPM toolkit) to the
latest helper scripts, configuration files, and templates.

Options:
  --base DIR          Base directory (default: auto-detect)
  --type TYPE         Deployment type: container or toolkit (default: auto-detect)
  --apply             Apply compose/config/RPM changes (default: report only)
  --restart           Restart services after updates (implies --apply)
  --update-systemd    Re-run install-systemd-units.sh (container only)
  --yes               Skip interactive confirmations
  --dry-run           Show what would change without modifying anything
  --version           Show script version
  --help, -h          Show this help message

Without --apply, the script runs in report-only mode showing what would change.
Phase 1 always refreshes the helper scripts in tools_scripts/ (also in
report-only and --dry-run mode); the other phases only report unless --apply.

Deployment types:
  container   perfSONAR testpoint via podman-compose/docker-compose
  toolkit     perfSONAR toolkit installed from RPM packages (dnf)

If --type is omitted, the script auto-detects based on the presence of
docker-compose.yml (container) or perfsonar RPM packages (toolkit).
EOF
}

parse_args() {
    while [[ $# -gt 0 ]]; do
        case "$1" in
            --base)       shift; BASE_DIR="${1:?--base requires a directory}"; shift ;;
            --type)       shift; DEPLOY_TYPE="${1:?--type requires container or toolkit}"; shift ;;
            --apply)      APPLY=true; shift ;;
            --restart)    RESTART=true; APPLY=true; shift ;;
            --update-systemd) UPDATE_SYSTEMD=true; shift ;;
            --yes)        AUTO_YES=true; shift ;;
            --dry-run)    DRY_RUN=true; shift ;;
            --version)    echo "$PROG_NAME version $VERSION"; exit 0 ;;
            -h|--help)    usage; exit 0 ;;
            *)            error "Unknown argument: $1"; usage; exit 2 ;;
        esac
    done

    # Validate --type if supplied
    if [[ -n "$DEPLOY_TYPE" ]] && [[ "$DEPLOY_TYPE" != "container" && "$DEPLOY_TYPE" != "toolkit" ]]; then
        error "--type must be 'container' or 'toolkit' (got: $DEPLOY_TYPE)"
        exit 2
    fi
}

# --- Phase 0: Preflight ---------------------------------------------------

# Auto-detect deployment type
detect_deploy_type() {
    # Explicit base dir with docker-compose → container
    if [[ -n "$BASE_DIR" && -f "$BASE_DIR/docker-compose.yml" ]]; then
        echo "container"
        return
    fi

    # Well-known container locations
    for d in /opt/perfsonar-tp /opt/perfsonar; do
        if [[ -f "$d/docker-compose.yml" ]]; then
            echo "container"
            return
        fi
    done

    # RPM packages present → toolkit
    if rpm -q perfsonar-toolkit &>/dev/null || rpm -q perfsonar-testpoint &>/dev/null; then
        echo "toolkit"
        return
    fi

    # Fallback: check for common perfsonar services
    if systemctl list-unit-files pscheduler-scheduler.service &>/dev/null; then
        echo "toolkit"
        return
    fi

    echo "unknown"
}

# Auto-detect base directory for the deployment type
detect_base_dir() {
    local dtype="$1"
    if [[ "$dtype" == "container" ]]; then
        for d in /opt/perfsonar-tp /opt/perfsonar; do
            if [[ -f "$d/docker-compose.yml" ]]; then
                echo "$d"
                return
            fi
        done
        echo "/opt/perfsonar-tp"
    else
        # Toolkit: look for tools_scripts in common locations
        for d in /opt/perfsonar-toolkit /opt/perfsonar-tp /opt/perfsonar; do
            if [[ -d "$d/tools_scripts" ]]; then
                echo "$d"
                return
            fi
        done
        echo "/opt/perfsonar-toolkit"
    fi
}

preflight() {
    info "perfSONAR Deployment Updater v${VERSION}"
    echo

    if [[ $EUID -ne 0 ]]; then
        error "This script must be run as root (or with sudo)."
        exit 1
    fi

    # Auto-detect deployment type if not specified
    if [[ -z "$DEPLOY_TYPE" ]]; then
        DEPLOY_TYPE=$(detect_deploy_type)
        if [[ "$DEPLOY_TYPE" == "unknown" ]]; then
            error "Could not auto-detect deployment type."
            error "Use --type container or --type toolkit to specify."
            exit 1
        fi
        info "Auto-detected deployment type: $DEPLOY_TYPE"
    fi

    # Auto-detect base directory if not specified
    if [[ -z "$BASE_DIR" ]]; then
        BASE_DIR=$(detect_base_dir "$DEPLOY_TYPE")
    fi

    if [[ ! -d "$BASE_DIR" ]]; then
        error "Base directory $BASE_DIR does not exist."
        error "This script updates an EXISTING deployment. Run the initial installer first."
        exit 1
    fi

    TOOLS_DIR="$BASE_DIR/tools_scripts"
    CONF_DIR="$BASE_DIR/conf"

    if [[ "$DEPLOY_TYPE" == "container" ]]; then
        COMPOSE_FILE="$BASE_DIR/docker-compose.yml"

        if [[ ! -f "$COMPOSE_FILE" ]]; then
            error "No docker-compose.yml found at $COMPOSE_FILE"
            error "This host does not appear to have a deployed container testpoint."
            exit 1
        fi

        # Detect container runtime
        if command -v podman >/dev/null 2>&1; then
            RUNTIME="podman"
            COMPOSE_CMD="podman-compose"
        elif command -v docker >/dev/null 2>&1; then
            RUNTIME="docker"
            COMPOSE_CMD="docker compose"
        else
            error "Neither podman nor docker found."
            exit 1
        fi

        info "Deployment type:   container"
        info "Base directory:    $BASE_DIR"
        info "Compose file:      $COMPOSE_FILE"
        info "Container runtime: $RUNTIME"

        # The orchestrator and install-systemd-units.sh run the testpoint from
        # a systemd unit (podman run --systemd=always ...). On such hosts the
        # compose file is NOT what runs the container, and restarts must go
        # through systemd.
        if [[ -f "$TESTPOINT_UNIT" ]]; then
            SYSTEMD_MANAGED=true
            if grep -q 'podman run' "$TESTPOINT_UNIT"; then
                UNIT_KIND="direct"
                info "Managed by:        systemd ($(basename "$TESTPOINT_UNIT"), podman run)"
            elif grep -q 'podman-compose\|docker compose\|docker-compose' "$TESTPOINT_UNIT"; then
                UNIT_KIND="compose"
                info "Managed by:        systemd ($(basename "$TESTPOINT_UNIT") → $COMPOSE_CMD; containers defined in docker-compose.yml)"
            else
                UNIT_KIND="other"
                info "Managed by:        systemd ($(basename "$TESTPOINT_UNIT"), unrecognised unit)"
            fi
        else
            info "Managed by:        $COMPOSE_CMD"
        fi
    else
        COMPOSE_FILE=""
        RUNTIME=""
        COMPOSE_CMD=""

        info "Deployment type:   toolkit (RPM)"
        info "Base directory:    $BASE_DIR"
        local ps_ver
        ps_ver=$(rpm -q perfsonar-toolkit 2>/dev/null || rpm -q perfsonar-testpoint 2>/dev/null || echo "not installed")
        info "perfSONAR package: $ps_ver"
    fi

    if [[ "$APPLY" == true ]]; then
        info "Mode: APPLY changes"
    else
        info "Mode: REPORT only (use --apply to make changes)"
    fi
    if [[ "$DRY_RUN" == true ]]; then
        info "Dry-run: no changes will be written"
    fi
    echo
}

# --- Phase 1: Update helper scripts ---------------------------------------
phase1_update_scripts() {
    info "Phase 1: Updating helper scripts..."
    if [[ "$APPLY" != true || "$DRY_RUN" == true ]]; then
        info "  (Helper scripts are refreshed in every mode; config, compose and unit changes are only reported.)"
    fi

    if [[ ! -d "$TOOLS_DIR" ]]; then
        mkdir -p "$TOOLS_DIR"
    fi

    # Save current versions for comparison
    local old_versions_file
    old_versions_file=$(mktemp)
    for f in "$TOOLS_DIR"/*.sh; do
        [[ -f "$f" ]] || continue
        local base ver
        base=$(basename "$f")
        ver=$(grep -m1 '^# Version:' "$f" 2>/dev/null | sed 's/^# Version: *//' || echo "?")
        echo "$base=$ver" >> "$old_versions_file"
    done

    # Re-run bootstrap to download latest scripts
    info "  Downloading latest scripts from repository..."
    local bootstrap_url="$TOOLS_SRC/install_tools_scripts.sh"
    local tmp_bootstrap
    tmp_bootstrap=$(mktemp)

    if ! curl -fsSL "$bootstrap_url" -o "$tmp_bootstrap" 2>/dev/null; then
        error "  Failed to download bootstrap script. Check network connectivity."
        rm -f "$tmp_bootstrap" "$old_versions_file"
        return 1
    fi
    chmod 0755 "$tmp_bootstrap"

    # Run the bootstrap (it downloads all scripts to tools_scripts/)
    if ! bash "$tmp_bootstrap" "$BASE_DIR" 2>&1 | sed 's/^/    /'; then
        warn "  Bootstrap reported warnings (see above)"
    fi
    rm -f "$tmp_bootstrap"

    # Compare versions
    local new_count=0 updated_count=0 unchanged_count=0
    for f in "$TOOLS_DIR"/*.sh; do
        [[ -f "$f" ]] || continue
        local base ver_new ver_old
        base=$(basename "$f")
        ver_new=$(grep -m1 '^# Version:' "$f" 2>/dev/null | sed 's/^# Version: *//' || echo "?")
        ver_old=$(grep "^${base}=" "$old_versions_file" 2>/dev/null | cut -d= -f2- || echo "")
        if [[ -z "$ver_old" ]]; then
            changed "  NEW: $base (v${ver_new})"
            new_count=$((new_count + 1))
        elif [[ "$ver_old" != "$ver_new" ]]; then
            changed "  UPDATED: $base (${ver_old} → ${ver_new})"
            updated_count=$((updated_count + 1))
        else
            unchanged_count=$((unchanged_count + 1))
        fi
    done
    rm -f "$old_versions_file"

    info "  Scripts: $updated_count updated, $new_count new, $unchanged_count unchanged"
    echo
}

# --- Phase 2: Update configuration files -----------------------------------

# Registry of host config files: source (relative to tools_scripts/) → dest (relative to base dir)
# Container deployments mount these into the container via compose volumes.
# shellcheck disable=SC2034 # used via nameref config_map
declare -A CONFIG_FILES_CONTAINER=(
    [node_exporter.defaults]="conf/node_exporter.defaults"
)

# Toolkit (RPM) deployments: config files that should be placed on the host.
# These are advisory overrides or additions not managed by the RPM package.
# shellcheck disable=SC2034 # used via nameref config_map
declare -A CONFIG_FILES_TOOLKIT=()
# (Currently empty — toolkit RPMs manage their own configs.  Future entries
# can be added here, e.g. sysctl drop-ins or tuned profiles.)

phase2_update_configs() {
    info "Phase 2: Checking host configuration files..."

    mkdir -p "$CONF_DIR"

    # Select the right registry
    local -n config_map
    if [[ "$DEPLOY_TYPE" == "container" ]]; then
        config_map=CONFIG_FILES_CONTAINER
    else
        config_map=CONFIG_FILES_TOOLKIT
    fi

    if [[ ${#config_map[@]} -eq 0 ]]; then
        ok "  No managed configuration files for $DEPLOY_TYPE deployments"
        echo
        return
    fi

    local updates=0
    for src_name in "${!config_map[@]}"; do
        local src_file="$TOOLS_DIR/$src_name"
        local dst_relative="${config_map[$src_name]}"
        local dst_file="$BASE_DIR/$dst_relative"

        if [[ ! -f "$src_file" ]]; then
            warn "  Source file not found in tools_scripts: $src_name (skipping)"
            continue
        fi

        if [[ ! -f "$dst_file" ]]; then
            changed "  NEW config: $dst_relative (not yet installed)"
            updates=$((updates + 1))
            if [[ "$APPLY" == true && "$DRY_RUN" != true ]]; then
                mkdir -p "$(dirname "$dst_file")"
                cp -p "$src_file" "$dst_file"
                info "    → Installed $dst_file"
                CONFIG_CHANGED=true
            fi
        elif ! cmp -s "$src_file" "$dst_file"; then
            changed "  UPDATED config: $dst_relative"
            # Show a concise diff
            if command -v diff >/dev/null 2>&1; then
                diff --unified=2 "$dst_file" "$src_file" 2>/dev/null | head -30 | sed 's/^/    /' || true
            fi
            updates=$((updates + 1))
            if [[ "$APPLY" == true && "$DRY_RUN" != true ]]; then
                local backup
                backup="${dst_file}.bak.$(date -u +%Y%m%dT%H%M%SZ)"
                cp -p "$dst_file" "$backup"
                cp -p "$src_file" "$dst_file"
                info "    → Updated $dst_file (backup: $backup)"
                CONFIG_CHANGED=true
            fi
        else
            ok "  $dst_relative is current"
        fi
    done

    if [[ $updates -eq 0 ]]; then
        ok "  All configuration files are up to date"
    fi
    echo
}

# --- Phase 3: Update compose (container) or RPMs (toolkit) -----------------

detect_compose_variant() {
    local compose_file="$1"
    if grep -q 'testpoint-entrypoint-wrapper' "$compose_file" 2>/dev/null; then
        echo "testpoint-le-auto"
    elif grep -q 'certbot' "$compose_file" 2>/dev/null; then
        echo "testpoint-le"
    else
        echo "testpoint"
    fi
}

phase3_container_compose() {
    info "Phase 3: Checking docker-compose.yml..."

    local variant
    variant=$(detect_compose_variant "$COMPOSE_FILE")
    local template_name="docker-compose.${variant}.yml"
    local template_file="$TOOLS_DIR/$template_name"

    info "  Detected deployment variant: $variant"
    info "  Template: $template_name"

    if [[ ! -f "$template_file" ]]; then
        warn "  Template file $template_file not found (may not have been downloaded yet)"
        echo
        return
    fi

    # Build the candidate: the template, with local customisations kept.
    local candidate
    candidate=$(mktemp)
    build_compose_candidate "$COMPOSE_FILE" "$template_file" "$candidate"

    if cmp -s "$COMPOSE_FILE" "$candidate"; then
        ok "  docker-compose.yml matches the latest template"
    elif cmp -s <(grep -Ev '^[[:space:]]*(#|$)' "$COMPOSE_FILE") <(grep -Ev '^[[:space:]]*(#|$)' "$candidate"); then
        # Only comments differ: refresh the text, no container restart needed.
        ok "  docker-compose.yml matches the latest template (comments differ only)"
        if [[ "$APPLY" == true && "$DRY_RUN" != true ]]; then
            cp -p "$COMPOSE_FILE" "${COMPOSE_FILE}.bak.$(date -u +%Y%m%dT%H%M%SZ)"
            cat "$candidate" > "$COMPOSE_FILE"
            info "    → Refreshed comments in $COMPOSE_FILE (no restart needed)"
        fi
    else
        changed "  docker-compose.yml differs from latest $template_name"
        COMPOSE_CHANGED=true

        if command -v diff >/dev/null 2>&1; then
            echo
            info "  Differences (current → new):"
            diff --unified=3 "$COMPOSE_FILE" "$candidate" 2>/dev/null | head -80 | sed 's/^/    /' || true
            echo
        fi

        if grep -qE '^[[:space:]]*-[[:space:]]*/etc/apache2:/etc/apache2' "$COMPOSE_FILE" && \
           ! grep -qE '^[[:space:]]*-[[:space:]]*/etc/apache2:/etc/apache2' "$candidate"; then
            info "  Note: the new file mounts only /etc/apache2/sites-available/default-ssl.conf"
            info "        from the host instead of all of /etc/apache2; the container's own Apache"
            info "        configuration is used for everything else. Host-side Apache changes"
            info "        outside default-ssl.conf will no longer apply."
        fi

        local missing_src
        missing_src=$(compose_missing_sources "$candidate")
        if [[ -n "$missing_src" ]]; then
            warn "  The new file bind-mounts host paths that do not exist:"
            while IFS= read -r m; do warn "    - $m"; done <<< "$missing_src"
            warn "  Not replacing docker-compose.yml (podman would refuse to start the container)."
            warn "  Create them first (Let's Encrypt hosts: seed_testpoint_host_dirs.sh --with-le)."
            COMPOSE_CHANGED=false
            rm -f "$candidate"
            echo
            return
        fi

        if [[ "$APPLY" == true && "$DRY_RUN" != true ]]; then
            if confirm "  Replace $COMPOSE_FILE with latest $template_name?"; then
                local backup
                backup="${COMPOSE_FILE}.bak.$(date -u +%Y%m%dT%H%M%SZ)"
                cp -p "$COMPOSE_FILE" "$backup"
                cat "$candidate" > "$COMPOSE_FILE"
                info "    → Updated $COMPOSE_FILE (backup: $backup)"
            else
                info "    → Skipped compose update"
                COMPOSE_CHANGED=false
            fi
        fi
    fi
    rm -f "$candidate"
    echo
}

# Copy template $2 to $3, re-enabling any volume line that is commented out in
# the template but active in the current file $1 (local opt-ins such as the
# node_exporter.defaults cpufreq workaround).
build_compose_candidate() {
    local current="$1" template="$2" out="$3" line active body
    : > "$out"
    while IFS= read -r line || [[ -n "$line" ]]; do
        if [[ "$line" =~ ^([[:space:]]*)#[[:space:]]*(-[[:space:]]+[^[:space:]].*)$ ]]; then
            body="${BASH_REMATCH[2]}"
            active="${BASH_REMATCH[1]}${body}"
            if awk -v b="$body" '{ t = $0; sub(/^[ \t]+/, "", t); sub(/[ \t]+$/, "", t); if (t == b) f = 1 } END { exit !f }' "$current" 2>/dev/null; then
                printf '%s# (enabled on this host; kept from the previous docker-compose.yml)\n' "${BASH_REMATCH[1]}" >> "$out"
                printf '%s\n' "$active" >> "$out"
                info "  Keeping local setting from current file: ${body}"
                continue
            fi
        fi
        printf '%s\n' "$line" >> "$out"
    done < "$template"

    # Keep the host's shared-memory size for the testpoint (first shm_size).
    local cur_shm
    cur_shm=$(awk '/^[[:space:]]+shm_size:/ {print $2; exit}' "$current")
    if [[ -n "$cur_shm" ]] && grep -qE '^[[:space:]]+shm_size:' "$out" && \
       ! grep -qE "^[[:space:]]+shm_size:[[:space:]]*${cur_shm}[[:space:]]*$" "$out"; then
        sed -i -E "0,/^([[:space:]]+shm_size:).*/s//\\1 ${cur_shm}/" "$out"
        info "  Keeping local setting from current file: shm_size: ${cur_shm}"
    fi
}

# Compose-wrapper unit: make sure the installed compose tool accepts the
# options in ExecStart. podman-compose 1.5.0 rejects e.g. '--shm-size' on
# 'up', so such a unit fails on every start (and after the next reboot).
# Bring a compose project down without orphaning volumes. 'compose down'
# removes the containers but not the anonymous volumes the image declares, and
# podman-compose's 'down -v' removes only named volumes. So: stop gracefully,
# remove this project's containers together with their anonymous volumes, then
# let 'down' clean up the network.
compose_down() {
    (cd "$BASE_DIR" && $COMPOSE_CMD stop 2>&1 | sed 's/^/    /') || true
    $RUNTIME ps -aq --filter "label=com.docker.compose.project.working_dir=$BASE_DIR" 2>/dev/null \
        | xargs -r $RUNTIME rm -f -v >/dev/null 2>&1 || true
    (cd "$BASE_DIR" && $COMPOSE_CMD down 2>&1 | grep -v 'no such container' | sed 's/^/    /') || true
}

# A compose-wrapper unit written by install-systemd-service.sh < 1.1.0 stops
# with a bare 'compose down', which orphans the containers' anonymous volumes
# on every restart. Replace it with the stop / rm -f -v / down sequence.
check_compose_unit_execstop() {
    local svc="$1" stop_line cmd
    grep -q 'rm -f -v' "$svc" && return 0
    stop_line=$(grep -m1 -E '^ExecStop=-?[^ ]+([ ]compose)? down[[:space:]]*$' "$svc" || true)
    [[ -n "$stop_line" ]] || return 0
    cmd=$(sed -E 's/^ExecStop=-?//; s/ down[[:space:]]*$//' <<< "$stop_line")

    changed "  $svc stops with '$cmd down', which orphans the containers' /var/log and PostgreSQL volumes on every restart"
    CHANGES_FOUND=1
    if [[ "$DRY_RUN" == true ]]; then
        info "  [DRY-RUN] Would patch ExecStop in $svc (stop, rm -f -v, down)"
        return 0
    fi
    if [[ "$APPLY" != true ]]; then
        warn "  Run with --apply to patch ExecStop."
        return 0
    fi
    local runtime_bin tmp
    runtime_bin=$(command -v "$RUNTIME" 2>/dev/null || echo "/usr/bin/$RUNTIME")
    cp -a "$svc" "${svc}.bak.$(date -u +%Y%m%dT%H%M%SZ)"
    tmp=$(mktemp)
    while IFS= read -r line; do
        if [[ "$line" == "$stop_line" ]]; then
            printf 'ExecStop=-%s stop\n' "$cmd"
            printf "ExecStop=-/bin/sh -c '%s ps -aq --filter label=com.docker.compose.project.working_dir=%s | xargs -r %s rm -f -v'\n" \
                "$runtime_bin" "$BASE_DIR" "$runtime_bin"
            printf 'ExecStop=%s down\n' "$cmd"
        else
            printf '%s\n' "$line"
        fi
    done < "$svc" > "$tmp"
    cat "$tmp" > "$svc" && rm -f "$tmp"
    systemctl daemon-reload
    ok "  ✓ Patched ExecStop in $svc (takes effect at the next stop; no restart needed)"
}

# A compose-wrapper unit must run perfSONAR-fix-apache-logrotate.sh after every
# start: only the testpoint-le-auto compose file starts the container through
# testpoint-entrypoint-wrapper.sh, so with the other compose files nothing else
# makes Apache's logs rotate in a newly created container.
check_compose_unit_execstartpost() {
    local svc="$1" helper="$TOOLS_DIR/perfSONAR-fix-apache-logrotate.sh" start_line tmp line
    grep -q 'perfSONAR-fix-apache-logrotate.sh' "$svc" && return 0
    start_line=$(grep -m1 '^ExecStart=' "$svc" || true)
    [[ -n "$start_line" ]] || return 0

    changed "  $svc does not fix Apache log rotation after a start (the container's Apache log then grows until the next restart)"
    CHANGES_FOUND=1
    if [[ "$DRY_RUN" == true ]]; then
        info "  [DRY-RUN] Would add ExecStartPost=-/bin/bash $helper to $svc"
        return 0
    fi
    if [[ "$APPLY" != true ]]; then
        warn "  Run with --apply to add ExecStartPost."
        return 0
    fi
    if [[ ! -f "$helper" ]]; then
        warn "  $helper not found; cannot patch the unit"
        return 0
    fi
    cp -a "$svc" "${svc}.bak.$(date -u +%Y%m%dT%H%M%SZ)"
    tmp=$(mktemp)
    while IFS= read -r line; do
        printf '%s\n' "$line"
        if [[ "$line" == "$start_line" ]]; then
            printf 'ExecStartPost=-/bin/bash %s\n' "$helper"
        fi
    done < "$svc" > "$tmp"
    cat "$tmp" > "$svc" && rm -f "$tmp"
    systemctl daemon-reload
    ok "  ✓ Added ExecStartPost to $svc (runs after the next start; no restart needed)"
}

check_compose_unit_execstart() {
    local svc="$1" exec_line opts bad=() o name help shm=""
    exec_line=$(grep -m1 '^ExecStart=' "$svc" | sed 's/^ExecStart=//')
    [[ "$exec_line" == *" up"* ]] || return 0
    opts=$(printf '%s' "${exec_line#* up}" | tr ' ' '\n' | grep -E '^-' || true)
    [[ -z "$opts" ]] && return 0
    help=$($COMPOSE_CMD up --help 2>&1 || true)
    while IFS= read -r o; do
        name="${o%%=*}"
        if ! grep -qE -- "(^|[[:space:],])${name}([[:space:],=]|$)" <<< "$help"; then
            bad+=("$o")
            [[ "$name" == "--shm-size" ]] && shm="${o#*=}"
        fi
    done <<< "$opts"
    [[ ${#bad[@]} -eq 0 ]] && return 0

    changed "  $svc passes options '$COMPOSE_CMD up' rejects: ${bad[*]}"
    changed "  The unit fails on every start (and the testpoint would not come back after a reboot)."
    CHANGES_FOUND=1
    if [[ "$APPLY" != true || "$DRY_RUN" == true ]]; then
        warn "  Run with --apply to fix (--shm-size is moved into docker-compose.yml as shm_size)."
        return 0
    fi
    local remaining=()
    for o in "${bad[@]}"; do
        if [[ "${o%%=*}" == "--shm-size" && -n "$shm" ]]; then
            cp -a "$svc" "${svc}.bak.$(date -u +%Y%m%dT%H%M%SZ)"
            sed -i "s/ ${o}//" "$svc"
            if grep -qE '^[[:space:]]+shm_size:' "$COMPOSE_FILE"; then
                sed -i -E "0,/^([[:space:]]+shm_size:).*/s//\\1 ${shm}/" "$COMPOSE_FILE"
            else
                sed -i -E "0,/^([[:space:]]+)pids_limit:.*/s//&\n\\1shm_size: ${shm}/" "$COMPOSE_FILE"
            fi
            ok "  ✓ Moved ${o} from the unit into docker-compose.yml (shm_size: ${shm})"
            SERVICE_FILE_CHANGED=true
        else
            remaining+=("$o")
        fi
    done
    if [[ ${#remaining[@]} -gt 0 ]]; then
        warn "  Remove these options from ExecStart in $svc by hand: ${remaining[*]}"
        warn "  Not restarting the testpoint until the unit can start."
        SKIP_RESTART=true
    fi
}

# Print host paths bind-mounted by compose file $1 that do not exist.
compose_missing_sources() {
    local f="$1" src
    grep -E '^[[:space:]]*-[[:space:]]*(\./|/)[^:[:space:]]+:' "$f" 2>/dev/null \
        | sed -E 's/^[[:space:]]*-[[:space:]]*//; s/:.*$//' \
        | while IFS= read -r src; do
            case "$src" in
                ./*) src="$BASE_DIR/${src#./}" ;;
            esac
            [[ -e "$src" ]] || echo "$src"
        done
}

phase3_toolkit_rpms() {
    info "Phase 3: Checking for perfSONAR RPM updates..."

    if ! command -v dnf >/dev/null 2>&1; then
        warn "  dnf not found; cannot check RPM updates"
        echo
        return
    fi

    info "  Refreshing repository metadata..."
    dnf clean expire-cache -q 2>/dev/null || true

    local update_list
    update_list=$(dnf check-update 'perfsonar*' 2>/dev/null || true)

    # dnf check-update returns exit 100 when updates exist, 0 when none
    if [[ -z "$update_list" ]] || ! echo "$update_list" | grep -qi 'perfsonar'; then
        ok "  All perfSONAR RPM packages are up to date"
    else
        changed "  perfSONAR RPM updates available:"
        echo "$update_list" | grep -i 'perfsonar' | sed 's/^/    /'
        RPM_UPDATES_AVAILABLE=true

        if [[ "$APPLY" == true && "$DRY_RUN" != true ]]; then
            if confirm "  Apply RPM updates now (dnf update 'perfsonar*')?"; then
                info "  Updating perfSONAR packages..."
                dnf update -y 'perfsonar*' 2>&1 | tail -20 | sed 's/^/    /'
                ok "  RPM updates applied"

                # Re-run post-install configuration scripts if they exist
                if [[ -x /usr/lib/perfsonar/scripts/configure_sysctl ]]; then
                    info "  Re-running configure_sysctl..."
                    /usr/lib/perfsonar/scripts/configure_sysctl 2>&1 | sed 's/^/    /' || true
                fi
            else
                info "  RPM update skipped"
                RPM_UPDATES_AVAILABLE=false
            fi
        fi
    fi

    # Also check for OS / kernel updates that matter for measurement hosts
    local os_updates
    os_updates=$(dnf check-update kernel iproute nftables 2>/dev/null | grep -E 'kernel|iproute|nftables' || true)
    if [[ -n "$os_updates" ]]; then
        warn "  Related OS package updates available (not auto-applied):"
        echo "$os_updates" | sed 's/^/    /'
        echo "    Run 'dnf update' to apply OS updates during a maintenance window."
    fi
    echo
}

phase3_update() {
    if [[ "$DEPLOY_TYPE" == "container" ]]; then
        phase3_container_compose
    else
        phase3_toolkit_rpms
    fi
}

# --- SELinux MCS label auto-fix (container LE variants) --------------------
#
# When a container mounts a host directory with :Z (private MCS relabeling)
# it stamps that container's random MCS categories onto the host path.  If
# two containers share the same host directory and one uses :Z, every
# recreation of that container locks the other container out with a 'Permission
# denied' or 'file does not exist' error from Apache.
#
# The compose files were fixed (v1.5.1) to use :z (shared) for certbot, but
# hosts that ran the old :Z compose will have stale MCS labels on disk.  This
# function detects and corrects them with --apply before any container restart.
fix_container_selinux_labels() {
    [[ "$DEPLOY_TYPE" == "container" ]] || return 0

    # Only relevant if SELinux is present and enforcing
    command -v getenforce >/dev/null 2>&1 || return 0
    [[ "$(getenforce 2>/dev/null)" == "Enforcing" ]] || return 0

    # Only applies to LE variants that use certbot
    grep -q 'certbot' "$COMPOSE_FILE" 2>/dev/null || return 0

    info "SELinux label check (shared directories in LE deployment)..."

    local dirs_to_fix=()
    for dir in /etc/letsencrypt /var/www/html; do
        [[ -d "$dir" ]] || continue
        # Private MCS categories appear as :s0:c<N> on the directory itself
        local ctx
        ctx=$(ls -dZ "$dir" 2>/dev/null | awk '{print $1}' || echo "")
        if echo "$ctx" | grep -qE ':s0:c[0-9]'; then
            dirs_to_fix+=("$dir")
        fi
    done

    if [[ ${#dirs_to_fix[@]} -eq 0 ]]; then
        ok "  SELinux labels on shared directories are correct"
        echo
        return 0
    fi

    warn "  Stale private SELinux MCS labels detected on shared directories:"
    for dir in "${dirs_to_fix[@]}"; do
        local ctx
        ctx=$(ls -dZ "$dir" 2>/dev/null | awk '{print $1}')
        warn "    $dir  [$ctx]"
    done
    warn "  These prevent Apache inside the container from reading TLS certificates"
    warn "  or serving web content (symptoms: connection refused / HTTP 403)."

    if [[ "$APPLY" != true ]]; then
        warn "  Run with --apply to automatically correct these labels."
        echo
        return 0
    fi

    if [[ "$DRY_RUN" == true ]]; then
        info "  [DRY-RUN] Would run: chcon -R -t container_file_t -l s0 ${dirs_to_fix[*]}"
        echo
        return 0
    fi

    info "  Correcting labels to shared container_file_t:s0 (no MCS restriction)..."
    local fixed=0
    for dir in "${dirs_to_fix[@]}"; do
        if chcon -R -t container_file_t -l s0 "$dir"; then
            ok "    Fixed: $dir"
            fixed=$((fixed + 1))
        else
            warn "    Failed to fix labels on $dir — check SELinux policy"
        fi
    done

    # If Apache failed inside an already-running container, restart it now so
    # service is restored immediately without needing a full container restart.
    if [[ $fixed -gt 0 ]] && command -v "$RUNTIME" >/dev/null 2>&1; then
        if "$RUNTIME" inspect perfsonar-testpoint &>/dev/null 2>&1; then
            local apache_state
            apache_state=$("$RUNTIME" exec perfsonar-testpoint \
                systemctl is-active apache2 2>/dev/null || echo "inactive")
            if [[ "$apache_state" != "active" ]]; then
                info "  Apache is not running inside container — restarting now..."
                if "$RUNTIME" exec perfsonar-testpoint systemctl start apache2 &>/dev/null; then
                    ok "    Apache started inside perfsonar-testpoint"
                else
                    warn "    Apache start failed — a container restart (--restart) will attempt recovery"
                fi
            else
                ok "    Apache is already running inside container"
            fi
        fi
    fi
    echo
}

# --- Fix stale systemd service file (container only) -----------------------
#
# Older versions of install-systemd-units.sh omitted two volume mounts from
# the perfsonar-testpoint.service unit:
#   1. /run/dbus:/run/dbus:ro  — (historical; no longer used since 1.8.0, see above)
#   2. <base>/conf/node_exporter.defaults:/etc/default/node_exporter:z
#        — required for the --no-collector.cpufreq workaround; without it,
#          node_exporter panics on its first scrape (procfs v0.10.0 bug:
#          "slice bounds out of range [13:12]").
#
# This function detects and patches the deployed service file in-place.
# phase4_container_restart handles daemon-reload + service restart.

# Image named in the direct unit's ExecStart.
unit_image() {
    grep -oE '[a-z0-9.-]+(:[0-9]+)?/[^ ;\\]*perfsonar-testpoint[^ ;\\]*' "$TESTPOINT_UNIT" 2>/dev/null | sed -n 1p || true
}

# Does image $1 have OSG feature $2 (label org.osg-htc.testpoint.features)?
# Only looks at local images; never pulls.
image_has_feature() {
    local feats
    [[ -n "$1" ]] || return 1
    feats=$($RUNTIME image inspect "$1" \
            --format '{{ index .Labels "org.osg-htc.testpoint.features" }}' 2>/dev/null || true)
    [[ " $feats " == *" $2 "* ]]
}

# The certbot unit is the long-running sidecar of install-systemd-units.sh < 1.9.0.
certbot_is_sidecar() {
    [[ -f "$CERTBOT_UNIT" ]] && grep -qE '^Type=simple|podman\.sock' "$CERTBOT_UNIT"
}

# Arguments that keep the unit's current image when re-running the installer.
installer_image_args() {
    local img
    img=$(unit_image)
    [[ -n "$img" ]] && printf -- '--image\n%s\n' "$img"
}

fix_stale_service_file() {
    if [[ "$DEPLOY_TYPE" != "container" ]]; then
        return
    fi

    local svc="/etc/systemd/system/perfsonar-testpoint.service"
    if [[ ! -f "$svc" ]]; then
        return
    fi

    info "Checking systemd service file for required volume mounts..."

    # Only units written by install-systemd-units.sh ('podman run ...') carry
    # their own mounts and health check. A compose-wrapper unit just runs
    # podman-compose; its containers, mounts and health checks come from
    # docker-compose.yml (Phase 3). Never convert it to a direct unit here:
    # that would drop compose-defined services such as certbot.
    if [[ "$UNIT_KIND" == "compose" ]]; then
        ok "  Unit runs $COMPOSE_CMD (compose); mounts and health check come from docker-compose.yml"
        check_compose_unit_execstart "$svc"
        check_compose_unit_execstop "$svc"
        check_compose_unit_execstartpost "$svc"
        echo
        return
    elif [[ "$UNIT_KIND" != "direct" ]]; then
        ok "  Unit kind: $UNIT_KIND; not checked"
        echo
        return
    fi

    # Stale mounts from install-systemd-units.sh < 1.4.0: sources that do not
    # exist on the host make podman refuse to start (exit 125), and a whole
    # /etc/apache2 bind mount hides the container's own Apache configuration.
    local stale=() src
    if grep -qE -- '-v /etc/apache2:/etc/apache2(:|[[:space:]])' "$svc"; then
        stale+=("whole /etc/apache2 bind mount")
    fi
    while IFS= read -r src; do
        [[ -n "$src" && ! -e "$src" ]] && stale+=("missing host path $src")
    done < <(grep -oE -- '-v [^ :]+:' "$svc" | sed -e 's/^-v //' -e 's/:$//')
    # install-systemd-units.sh < 1.5.0: host /run/dbus mounted over the
    # container's (its dbus.socket fails), and no container health check (the
    # health-monitor timer then never acts).
    if grep -q -- '-v /run/dbus:/run/dbus' "$svc"; then
        stale+=("host /run/dbus bind mount (breaks the container's dbus.socket)")
    fi
    if ! grep -q -- '--health-cmd' "$svc"; then
        stale+=("no container health check (--health-cmd)")
    fi
    if ! grep -q -- '--shm-size' "$svc"; then
        stale+=("no --shm-size=512m (PostgreSQL needs more than the 64 MB default)")
    fi
    if ! grep -q -- '--pids-limit' "$svc"; then
        stale+=("no --pids-limit=8192 (podman's default of 2048 processes is too low for a busy testpoint)")
    fi
    if grep -q 'podman rm -f perfsonar-testpoint' "$svc"; then
        stale+=("'podman rm -f' without -v (orphans the container's /var/log and PostgreSQL volumes on every restart)")
    fi
    if grep -q 'io.containers.autoupdate' "$svc"; then
        stale+=("io.containers.autoupdate label (podman-auto-update fails on it; perfsonar-auto-update.timer handles updates)")
    fi
    # install-systemd-units.sh < 1.9.0 with a current image (see 1.19.0 notes).
    local img
    img=$(unit_image)
    if image_has_feature "$img" tls-auto; then
        if grep -qE -- '-v /var/www/html:|-v /etc/apache2/sites-available/default-ssl.conf:' "$svc"; then
            stale+=("host /var/www/html or default-ssl.conf mounted (the image chooses its certificate itself; these hide image files and fixes)")
        fi
        if grep -q 'testpoint-entrypoint-wrapper.sh' "$svc"; then
            stale+=("starts through testpoint-entrypoint-wrapper.sh (not needed with this image)")
        fi
    fi
    if image_has_feature "$img" state-dirs && ! grep -q -- ':/var/lib/perfsonar/lsregistrationdaemon' "$svc"; then
        stale+=("LS registration and pSConfig state not persisted (lost at every restart)")
    fi
    # install-systemd-units.sh < 1.10.0 (see 1.20.0 notes).
    if ! grep -q -- ':/var/lib/prometheus/node-exporter' "$svc"; then
        stale+=("no node_exporter textfile directory mount (host metrics such as time sync, image digest and update results do not reach /node_exporter/metrics)")
    fi

    if [[ ${#stale[@]} -gt 0 ]]; then
        changed "  Service file is out of date:"
        for src in "${stale[@]}"; do
            changed "    - $src"
        done
        CHANGES_FOUND=1
        local installer="$TOOLS_DIR/install-systemd-units.sh"
        local img_args=()
        mapfile -t img_args < <(installer_image_args)
        if [[ "$DRY_RUN" == true ]]; then
            info "  [DRY-RUN] Would run: $installer --install-dir $BASE_DIR --force ${img_args[*]}"
            echo
            return
        fi
        if [[ "$APPLY" != true ]]; then
            warn "  Run with --apply to regenerate the unit."
            echo
            return
        fi
        if [[ ! -f "$installer" ]]; then
            warn "  install-systemd-units.sh not found in $TOOLS_DIR; cannot regenerate unit"
            echo
            return
        fi
        if bash "$installer" --install-dir "$BASE_DIR" --force "${img_args[@]}" 2>&1 | sed 's/^/    /'; then
            ok "  ✓ Regenerated $svc"
            SERVICE_FILE_CHANGED=true
        else
            warn "  install-systemd-units.sh failed; see output above"
        fi
        echo
        return
    fi

    local missing=()
    grep -q 'node_exporter.defaults' "$svc" || missing+=("node_exporter.defaults")

    if [[ ${#missing[@]} -eq 0 ]]; then
        ok "  Service file has all required volume mounts"
        echo
        return
    fi

    changed "  Service file missing volume mounts: ${missing[*]}"
    CHANGES_FOUND=1

    if [[ "$DRY_RUN" == true ]]; then
        info "  [DRY-RUN] Would patch: $svc"
        echo
        return
    fi

    if [[ "$APPLY" != true ]]; then
        echo
        return
    fi

    # Patch in-place with awk: insert missing mounts after the tools_scripts volume line
    if ! grep -q 'node_exporter.defaults' "$svc"; then
        awk -v base="$BASE_DIR" \
            '/tools_scripts.*:ro/{print; print "  -v " base "/conf/node_exporter.defaults:/etc/default/node_exporter:z \\"; next}1' \
            "$svc" > "${svc}.tmp" && mv "${svc}.tmp" "$svc"
    fi

    ok "  ✓ Patched $svc with missing volume mounts"
    SERVICE_FILE_CHANGED=true
    echo
}

# --- Phase 4: Restart services ---------------------------------------------

# perfSONAR toolkit services to restart after RPM updates
TOOLKIT_SERVICES=(
    pscheduler-scheduler
    pscheduler-runner
    pscheduler-archiver
    pscheduler-ticker
    psconfig-pscheduler-agent
    owamp-server
    perfsonar-lsregistrationdaemon
    httpd
)

# Print the commands to restart the container the right way for this host.
print_container_restart_hint() {
    local prefix="${1:-    }"
    if [[ "$SYSTEMD_MANAGED" == true ]]; then
        echo "${prefix}systemctl daemon-reload && systemctl restart perfsonar-testpoint.service"
        if certbot_is_sidecar; then
            echo "${prefix}systemctl restart perfsonar-certbot.service"
        fi
    else
        # 'rm -f -v' before 'down': compose down alone orphans the containers' anonymous volumes
        echo "${prefix}cd $BASE_DIR && $COMPOSE_CMD stop && $RUNTIME ps -aq --filter label=com.docker.compose.project.working_dir=$BASE_DIR | xargs -r $RUNTIME rm -f -v; $COMPOSE_CMD down && $COMPOSE_CMD up -d"
    fi
}

# Restart via systemd and wait for the container to come up.
restart_via_systemd() {
    if [[ "$SKIP_RESTART" == true ]]; then
        warn "  Not restarting: the unit cannot start as configured (see above)."
        return 1
    fi
    local before rc=0
    before=$($RUNTIME inspect -f '{{.State.StartedAt}}' perfsonar-testpoint 2>/dev/null || true)
    info "  Reloading systemd configuration..."
    systemctl daemon-reload 2>&1 | sed 's/^/    /' || true
    # Clear a restart-loop/failed state so the restart is attempted cleanly.
    systemctl reset-failed perfsonar-testpoint.service >/dev/null 2>&1 || true

    if [[ "$UNIT_KIND" == "compose" ]] && ! systemctl is-active --quiet perfsonar-testpoint.service; then
        # systemd only runs ExecStop (compose down) for a unit that started
        # successfully; bring existing containers down so 'up' recreates them.
        info "  Unit is not active; running '$COMPOSE_CMD down' first so the containers are recreated..."
        compose_down
        info "  Starting perfsonar-testpoint.service..."
        systemctl start perfsonar-testpoint.service 2>&1 | sed 's/^/    /' || rc=$?
    else
        info "  Restarting perfsonar-testpoint.service..."
        systemctl restart perfsonar-testpoint.service 2>&1 | sed 's/^/    /' || rc=$?
    fi
    if [[ $rc -ne 0 ]] || ! systemctl is-active --quiet perfsonar-testpoint.service; then
        warn "  perfsonar-testpoint.service failed to (re)start. Last service log lines:"
        journalctl -u perfsonar-testpoint.service -n 20 --no-pager 2>&1 | sed 's/^/    /' || true
        return 1
    fi
    if certbot_is_sidecar; then
        info "  Restarting perfsonar-certbot.service..."
        systemctl restart perfsonar-certbot.service 2>&1 | sed 's/^/    /' || true
    fi

    info "  Waiting up to 120s for a new perfsonar-testpoint container to be running..."
    local i state="" started=""
    for i in $(seq 1 24); do
        state=$($RUNTIME inspect -f '{{.State.Status}}' perfsonar-testpoint 2>/dev/null || true)
        started=$($RUNTIME inspect -f '{{.State.StartedAt}}' perfsonar-testpoint 2>/dev/null || true)
        if [[ "$state" == "running" && -n "$started" && "$started" != "$before" ]]; then
            ok "  Container restarted and running (after $((i * 5))s; started $started)"
            return 0
        fi
        sleep 5
    done
    if [[ "$state" == "running" && "$started" == "$before" ]]; then
        warn "  perfsonar-testpoint is still the OLD container (started $before): the restart did not take effect."
    else
        warn "  perfsonar-testpoint is not running (state: ${state:-absent})."
    fi
    warn "  Last service log lines:"
    journalctl -u perfsonar-testpoint.service -n 20 --no-pager 2>&1 | sed 's/^/    /' || true
    return 1
}

phase4_container_restart() {
    info "Phase 4: Container management..."

    if [[ ( "$APPLY" != true || "$DRY_RUN" == true ) && "$CHANGES_FOUND" -ne 0 ]]; then
        info "  Nothing applied. Run with --apply --restart to apply the changes reported above"
        info "  (the container is restarted only if they require it)."
        echo
        return
    fi

    if [[ "$COMPOSE_CHANGED" != true && "$CONFIG_CHANGED" != true && "$SERVICE_FILE_CHANGED" != true && "$RESOLVER_CHANGED" != true ]]; then
        ok "  No compose, config, service file or resolver changes detected — container restart not needed"
        echo
        return
    fi

    if [[ "$RESTART" != true ]]; then
        if [[ "$APPLY" != true || "$DRY_RUN" == true ]]; then
            info "  Nothing applied; these changes need a container restart."
            info "  Run with --apply --restart to apply them and recreate the container."
        else
            warn "  Changes were applied but container was NOT restarted."
            warn "  Run with --restart to recreate the container, or manually:"
            print_container_restart_hint "    " | while IFS= read -r line; do warn "$line"; done
        fi
        echo
        return
    fi

    if [[ "$DRY_RUN" == true ]]; then
        if [[ "$SYSTEMD_MANAGED" == true ]]; then
            info "  [DRY-RUN] Would run: systemctl daemon-reload && systemctl restart perfsonar-testpoint.service"
        else
            info "  [DRY-RUN] Would recreate containers via: $COMPOSE_CMD down && $COMPOSE_CMD up -d"
        fi
        echo
        return
    fi

    if confirm "  Recreate containers now? This will briefly interrupt perfSONAR services."; then
        if [[ "$SYSTEMD_MANAGED" == true ]]; then
            # Never use compose on a systemd-managed host: the unit owns the
            # container and supplies the flags the testpoint image needs.
            if [[ "$COMPOSE_CHANGED" == true ]]; then
                info "  Note: docker-compose.yml was updated, but this host runs the testpoint"
                info "        from $(basename "$TESTPOINT_UNIT"); compose is not used to start it."
            fi
            restart_via_systemd || warn "  Check: systemctl status perfsonar-testpoint --no-pager"
        else
            info "  Stopping containers..."
            compose_down
            info "  Starting containers with updated compose..."
            (cd "$BASE_DIR" && $COMPOSE_CMD up -d 2>&1 | sed 's/^/    /')

            info "  Waiting 15s for container startup..."
            sleep 15
            if $RUNTIME ps --filter name=perfsonar-testpoint --format '{{.Status}}' 2>/dev/null | grep -qi "up\|healthy"; then
                ok "  Container is running"
            else
                warn "  Container may not be fully ready yet — check with: $RUNTIME ps"
            fi
        fi
    else
        info "  Container restart skipped"
    fi
    echo
}

phase4_toolkit_restart() {
    info "Phase 4: Service management..."

    if [[ "$RPM_UPDATES_AVAILABLE" != true && "$CONFIG_CHANGED" != true ]]; then
        ok "  No RPM or config changes detected — service restart not needed"
        echo
        return
    fi

    if [[ "$RESTART" != true ]]; then
        if [[ "$APPLY" != true || "$DRY_RUN" == true ]]; then
            info "  Nothing applied; these changes need a restart of the perfSONAR services."
            info "  Run with --apply --restart to apply them and restart the services."
        else
            warn "  Changes were applied but services were NOT restarted."
            warn "  Run with --restart to restart perfSONAR services, or manually:"
            warn "    systemctl restart ${TOOLKIT_SERVICES[*]}"
        fi
        echo
        return
    fi

    if [[ "$DRY_RUN" == true ]]; then
        info "  [DRY-RUN] Would restart: ${TOOLKIT_SERVICES[*]}"
        echo
        return
    fi

    if confirm "  Restart perfSONAR services now? Tests in progress may be interrupted."; then
        info "  Restarting perfSONAR services..."
        local svc
        for svc in "${TOOLKIT_SERVICES[@]}"; do
            if systemctl is-enabled "$svc" &>/dev/null; then
                systemctl restart "$svc" 2>&1 | sed 's/^/    /' || true
                ok "    $svc restarted"
            fi
        done

        # Brief health check
        sleep 5
        local running=0 total=0
        for svc in "${TOOLKIT_SERVICES[@]}"; do
            if systemctl is-enabled "$svc" &>/dev/null; then
                total=$((total + 1))
                if systemctl is-active "$svc" &>/dev/null; then
                    running=$((running + 1))
                fi
            fi
        done
        info "  Services: $running/$total active"
    else
        info "  Service restart skipped"
    fi
    echo
}

phase4_restart() {
    if [[ "$DEPLOY_TYPE" == "container" ]]; then
        phase4_container_restart
    else
        phase4_toolkit_restart
    fi
}

# --- Phase 5: Update systemd units (container only) -----------------------

phase5_systemd() {
    if [[ "$DEPLOY_TYPE" == "toolkit" ]]; then
        # Toolkit deployments manage services via RPM scriptlets, not custom units
        return
    fi

    if [[ "$UPDATE_SYSTEMD" != true ]]; then
        return
    fi

    info "Phase 5: Updating systemd units..."

    local installer="$TOOLS_DIR/install-systemd-units.sh"
    if [[ ! -x "$installer" ]]; then
        warn "  install-systemd-units.sh not found or not executable in $TOOLS_DIR"
        echo
        return
    fi

    if [[ "$DRY_RUN" == true ]]; then
        info "  [DRY-RUN] Would run: $installer --install-dir $BASE_DIR --auto-update"
        echo
        return
    fi

    if confirm "  Refresh systemd units (service + auto-update timer)?"; then
        bash "$installer" --install-dir "$BASE_DIR" --auto-update 2>&1 | sed 's/^/    /'
        ok "  Systemd units refreshed"
    fi
    echo
}

# --- Summary ---------------------------------------------------------------

print_summary() {
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
    info "Deployment type: $DEPLOY_TYPE"
    if [[ "$CHANGES_FOUND" -eq 0 ]]; then
        ok "Deployment is fully up to date. No changes needed."
    elif [[ "$APPLY" == true && "$DRY_RUN" != true ]]; then
        info "Update complete. Changes were applied."
        local needs_restart=false
        if [[ "$DEPLOY_TYPE" == "container" ]]; then
            if [[ "$COMPOSE_CHANGED" == true || "$CONFIG_CHANGED" == true || "$SERVICE_FILE_CHANGED" == true || "$RESOLVER_CHANGED" == true ]]; then
                needs_restart=true
            fi
        else
            if [[ "$RPM_UPDATES_AVAILABLE" == true || "$CONFIG_CHANGED" == true ]]; then
                needs_restart=true
            fi
        fi
        if [[ "$needs_restart" == true && "$RESTART" != true ]]; then
            warn "Service restart pending. Run with --restart or manually:"
            if [[ "$DEPLOY_TYPE" == "container" ]]; then
                print_container_restart_hint "  "
            else
                echo "  systemctl restart ${TOOLKIT_SERVICES[*]}"
            fi
        fi
    else
        warn "Changes detected but NOT applied (report-only mode)."
        echo "  Re-run with --apply to apply changes."
        echo "  Re-run with --apply --restart to apply and restart services."
    fi
    echo "━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━━"
}

# --- Self-update relaunch --------------------------------------------------
#
# Phase 1 may download a newer version of this very script into tools_scripts/.
# If the running script is then an older version, bash could:
#   a) continue executing with stale logic (features missing), or
#   b) crash with a syntax error if bash buffered old file contents and
#      then re-reads from the overwritten file at an unexpected offset.
#
# Solution: after Phase 1, compare the version embedded in the newly-installed
# tools_scripts copy with $VERSION. If they differ, exec() the new script with
# the original arguments. exec() replaces this process entirely — the new
# script starts cleanly from line 1 with no risk of reading stale content.
maybe_relaunch_if_self_updated() {
    local new_script="$TOOLS_DIR/update-perfsonar-deployment.sh"
    [[ -f "$new_script" ]] || return 0

    # Extract the leading semver from the first '# Version:' line.
    local new_version
    new_version=$(grep -m1 '^# Version:' "$new_script" 2>/dev/null \
        | awk '{print $3}' || true)
    [[ -n "$new_version" ]] || return 0
    [[ "$new_version" != "$VERSION" ]] || return 0

    # Relaunch at most once per run. If the header version and VERSION ever
    # disagree again, an unguarded relaunch loops forever through Phase 1.
    if [[ -n "${PS_UPDATER_RELAUNCHED:-}" ]]; then
        warn "Already relaunched once (running $VERSION, file says $new_version); continuing without relaunching again."
        return 0
    fi
    export PS_UPDATER_RELAUNCHED=1

    echo
    info "This script was updated ($VERSION → $new_version) during Phase 1."
    info "Re-launching updated script to continue with remaining phases..."
    echo
    exec "$new_script" "${ORIGINAL_ARGS[@]}"
}

# --- DNS resolver: parallel A/AAAA query stall -----------------------------
#
# glibc sends A and AAAA queries in parallel from one socket. If one reply is
# dropped (e.g. conntrack race with a stateful firewall) every dual-stack
# lookup waits for the 5 s resolver timeout and pScheduler (2-3 s timeouts)
# reports the host as unresolvable. check-perfsonar-dns.sh detects this and,
# with --fix-resolver, sets single-request-reopen through NetworkManager.

fix_dns_resolver() {
    local checker="$TOOLS_DIR/check-perfsonar-dns.sh"
    if [[ ! -f "$checker" ]]; then
        return
    fi
    if ! grep -q -- '--fix-resolver' "$checker" 2>/dev/null; then
        return
    fi
    command -v python3 >/dev/null 2>&1 || return 0

    info "Checking DNS resolver for the parallel A/AAAA query stall..."
    local rc=0
    if [[ "$APPLY" == true && "$DRY_RUN" != true ]]; then
        bash "$checker" --fix-resolver --no-restart 2>&1 | sed 's/^/    /' || rc=$?
    else
        bash "$checker" --check-resolver 2>&1 | sed 's/^/    /' || rc=$?
    fi
    case "$rc" in
        0)  ok "  Resolver OK" ;;
        10) changed "  Resolver fixed (single-request-reopen set via NetworkManager)"
            CHANGES_FOUND=1
            if [[ "$DEPLOY_TYPE" == "container" ]]; then
                RESOLVER_CHANGED=true
            fi ;;
        1)  changed "  Parallel-query DNS stall detected"
            CHANGES_FOUND=1
            if [[ "$APPLY" != true ]]; then
                warn "  Run with --apply to fix it."
            fi ;;
        5)  warn "  DNS lookups are slow for another reason — check the nameservers" ;;
        *)  warn "  Resolver check could not run (exit $rc)" ;;
    esac
    echo
}

# --- Let's Encrypt: certbot unit, Podman socket, certificate expiry ---------
#
# On Let's Encrypt hosts certbot renews the certificate (standalone, port 80)
# and its deploy hook makes Apache in the testpoint load the new one through
# the host's Podman socket. Each of these broke silently on real hosts:
# a missing certbot unit (psmsu01: certificate expired for 10 weeks), a
# certbot unit without --security-opt label=disable (SELinux denied the hook),
# and podman.socket not enabled.

le_host() {
    [[ -f "$CERTBOT_UNIT" ]] && return 0
    if [[ "$UNIT_KIND" == "direct" ]]; then
        grep -qE -- '-v /etc/letsencrypt:' "$TESTPOINT_UNIT" 2>/dev/null && return 0
        return 1
    fi
    [[ -n "${COMPOSE_FILE:-}" ]] && grep -qE '^[[:space:]]*certbot:' "$COMPOSE_FILE" 2>/dev/null
}

check_letsencrypt() {
    [[ "$DEPLOY_TYPE" == "container" ]] || return 0
    le_host || return 0

    local applying=false
    [[ "$APPLY" == true && "$DRY_RUN" != true ]] && applying=true

    info "Let's Encrypt checks..."

    # 1. certbot unit (direct 'podman run' hosts; compose hosts get certbot
    #    and its security_opt from docker-compose.yml)
    if [[ "$UNIT_KIND" == "direct" ]]; then
        local problems=()
        if [[ ! -f "$CERTBOT_UNIT" ]]; then
            problems+=("no perfsonar-certbot.service: the certificate is never renewed")
        elif certbot_is_sidecar; then
            problems+=("long-running certbot sidecar with the host's Podman socket and certbot:latest (replaced by perfsonar-certbot.timer)")
        elif [[ ! -f "$CERTBOT_TIMER" ]]; then
            problems+=("no perfsonar-certbot.timer: the certificate is never renewed")
        fi
        if [[ ${#problems[@]} -gt 0 ]]; then
            local p
            changed "  Certbot unit needs repair:"
            for p in "${problems[@]}"; do changed "    - $p"; done
            CHANGES_FOUND=1
            local installer="$TOOLS_DIR/install-systemd-units.sh"
            local img_args=()
            mapfile -t img_args < <(installer_image_args)
            if [[ "$DRY_RUN" == true ]]; then
                info "  [DRY-RUN] Would run: $installer --install-dir $BASE_DIR --force --with-certbot ${img_args[*]}"
            elif [[ "$APPLY" != true ]]; then
                warn "  Run with --apply to regenerate the certbot unit."
            elif [[ ! -f "$installer" ]]; then
                warn "  install-systemd-units.sh not found in $TOOLS_DIR; cannot regenerate the certbot unit"
            else
                local before_sum after_sum
                before_sum=$(md5sum "$TESTPOINT_UNIT" 2>/dev/null | cut -d' ' -f1)
                if bash "$installer" --install-dir "$BASE_DIR" --force --with-certbot "${img_args[@]}" 2>&1 | sed 's/^/    /'; then
                    ok "  ✓ Regenerated $CERTBOT_UNIT"
                    after_sum=$(md5sum "$TESTPOINT_UNIT" 2>/dev/null | cut -d' ' -f1)
                    if [[ "$before_sum" != "$after_sum" ]]; then
                        SERVICE_FILE_CHANGED=true
                    fi
                    systemctl daemon-reload >/dev/null 2>&1 || true
                    if certbot_is_sidecar; then
                        if [[ "$RESTART" == true ]]; then
                            info "  Restarting perfsonar-certbot.service..."
                            systemctl restart perfsonar-certbot.service 2>&1 | sed 's/^/    /' || true
                        else
                            warn "  Start it with: systemctl restart perfsonar-certbot.service"
                        fi
                    fi
                else
                    warn "  install-systemd-units.sh failed; see output above"
                fi
            fi
        else
            ok "  Certbot unit OK"
        fi
    fi

    # 2. Podman socket for the deploy hook (old sidecar and compose only)
    if [[ "$UNIT_KIND" == "direct" ]] && ! certbot_is_sidecar; then
        :
    elif systemctl is-active --quiet podman.socket 2>/dev/null; then
        ok "  podman.socket active"
    else
        changed "  podman.socket is not active: the deploy hook cannot reach the testpoint,"
        changed "  so renewed certificates are not loaded"
        CHANGES_FOUND=1
        if [[ "$applying" == true ]]; then
            if systemctl enable --now podman.socket >/dev/null 2>&1; then
                ok "  ✓ Enabled podman.socket"
            else
                warn "  Could not enable podman.socket; check: systemctl status podman.socket"
            fi
        elif [[ "$DRY_RUN" == true ]]; then
            info "  [DRY-RUN] Would run: systemctl enable --now podman.socket"
        else
            warn "  Run with --apply to enable it (systemctl enable --now podman.socket)."
        fi
    fi

    # 3. Is certbot running (sidecar), or its timer enabled and passing?
    local running
    running=$($RUNTIME ps --filter name='^certbot$' --format '{{.Names}}' 2>/dev/null || true)
    if [[ -f "$CERTBOT_TIMER" ]] && ! certbot_is_sidecar; then
        local result last
        if systemctl is-enabled --quiet perfsonar-certbot.timer 2>/dev/null; then
            result=$(systemctl show perfsonar-certbot.service -p Result --value 2>/dev/null || true)
            last=$(systemctl show perfsonar-certbot.service -p ExecMainExitTimestamp --value 2>/dev/null || true)
            if [[ -z "$last" ]]; then
                ok "  perfsonar-certbot.timer enabled (no renewal run yet)"
            elif [[ "$result" == "success" ]]; then
                ok "  perfsonar-certbot.timer enabled; last run $last succeeded"
            else
                warn "  perfsonar-certbot.timer enabled, but the last run ($last) ended with: $result"
                warn "  Check: journalctl -u perfsonar-certbot.service"
            fi
        else
            warn "  perfsonar-certbot.timer is not enabled: certificates are not renewed."
            warn "  Enable it with: systemctl enable --now perfsonar-certbot.timer"
        fi
    elif [[ -n "$running" ]]; then
        ok "  certbot container running"
    else
        warn "  certbot container is not running: certificates are not being renewed."
        if [[ -f "$CERTBOT_UNIT" ]]; then
            warn "  Check: systemctl status perfsonar-certbot.service; start: systemctl enable --now perfsonar-certbot.service"
        fi
    fi

    # 4. Certificate expiry
    local cert name end
    for cert in /etc/letsencrypt/live/*/cert.pem; do
        [[ -f "$cert" ]] || continue
        name=$(basename "$(dirname "$cert")")
        end=$(openssl x509 -noout -enddate -in "$cert" 2>/dev/null | cut -d= -f2)
        if ! openssl x509 -noout -checkend 0 -in "$cert" >/dev/null 2>&1; then
            warn "  Certificate $name EXPIRED on $end"
        elif ! openssl x509 -noout -checkend 1209600 -in "$cert" >/dev/null 2>&1; then
            warn "  Certificate $name expires within 14 days ($end); certbot should renew it — check: journalctl -u perfsonar-certbot.service (or podman logs certbot)"
        else
            ok "  Certificate $name valid until $end"
        fi
        check_served_cert "$name" "$cert" "$applying"
    done
    echo
}

# 5. Is Apache serving the certificate that is on disk?
#
# Apache in the testpoint reads its certificate only when it starts or
# reloads. If the deploy hook never ran (podman.socket off, SELinux, an older
# hook), certbot renews the file in /etc/letsencrypt/live but Apache keeps
# serving the old certificate until it expires, while the expiry check above
# still reports the file as valid.

served_cert() {   # $1 = server name; prints the PEM certificate Apache serves
    local addr pem
    for addr in 127.0.0.1 "$1"; do
        pem=$(echo | timeout 10 openssl s_client -connect "$addr:443" -servername "$1" 2>/dev/null \
              | openssl x509 2>/dev/null) || true
        if [[ -n "$pem" ]]; then
            printf '%s\n' "$pem"
            return 0
        fi
    done
    return 1
}

cert_fp()  { openssl x509 -noout -fingerprint -sha256 2>/dev/null | cut -d= -f2; }
cert_end() { openssl x509 -noout -enddate 2>/dev/null | cut -d= -f2; }

check_served_cert() {
    local name="$1" cert="$2" applying="$3"
    local state served file_fp served_fp file_end served_end file_ts served_ts

    state=$($RUNTIME inspect -f '{{.State.Status}}' perfsonar-testpoint 2>/dev/null || true)
    [[ "$state" == "running" ]] || return 0

    if ! served=$(served_cert "$name"); then
        warn "  Could not fetch the certificate Apache serves for $name on port 443; not compared"
        return 0
    fi
    file_fp=$(cert_fp < "$cert")
    served_fp=$(cert_fp <<< "$served")
    if [[ -n "$file_fp" && "$file_fp" == "$served_fp" ]]; then
        ok "  Apache serves the current certificate for $name"
        return 0
    fi

    file_end=$(cert_end < "$cert")
    served_end=$(cert_end <<< "$served")
    file_ts=$(date -d "$file_end" +%s 2>/dev/null || echo 0)
    served_ts=$(date -d "$served_end" +%s 2>/dev/null || echo 0)
    if [[ "$served_ts" -ge "$file_ts" ]]; then
        warn "  Apache serves a different certificate for $name (valid until $served_end) than"
        warn "  $cert (valid until $file_end); check the SSLCertificateFile paths in the testpoint"
        return 0
    fi

    changed "  Apache still serves an OLDER certificate for $name (valid until $served_end);"
    changed "  certbot renewed it (valid until $file_end) but Apache was never reloaded"
    CHANGES_FOUND=1
    if [[ "$applying" == true ]]; then
        if $RUNTIME exec perfsonar-testpoint systemctl reload apache2 >/dev/null 2>&1; then
            sleep 2
            if [[ "$(served_cert "$name" | cert_fp)" == "$file_fp" ]]; then
                ok "  ✓ Reloaded Apache; it now serves the renewed certificate"
            else
                warn "  Reloaded Apache but it still does not serve $cert; check the SSLCertificateFile paths"
            fi
        else
            warn "  Could not reload Apache (try: $RUNTIME exec perfsonar-testpoint systemctl reload apache2)"
        fi
    elif [[ "$DRY_RUN" == true ]]; then
        info "  [DRY-RUN] Would run: $RUNTIME exec perfsonar-testpoint systemctl reload apache2"
    else
        warn "  Run with --apply to reload Apache (no restart), or: $RUNTIME exec perfsonar-testpoint systemctl reload apache2"
    fi
}

# --- Multi-NIC ARP / rp_filter ----------------------------------------------
#
# Several NICs with global IPv4 addresses on one host need arp_ignore=1 and
# arp_announce=2, or every NIC answers ARP for every local address ("ARP flux")
# and traffic for one test address can arrive on another card; strict
# rp_filter (1) can then drop it. Linux applies max(all, <dev>) for these.

MULTINIC_SYSCTL_FILE="/etc/sysctl.d/90-perfsonar-multinic.conf"

sysctl_val() { cat "/proc/sys/net/ipv4/conf/$1/$2" 2>/dev/null || echo 0; }

check_multinic_arp() {
    local devs=() dev
    while IFS= read -r dev; do
        case "$dev" in
            lo|podman*|cni*|docker*|veth*|virbr*|br-*) continue ;;
        esac
        [[ " ${devs[*]} " == *" $dev "* ]] || devs+=("$dev")
    done < <(ip -4 -o addr show scope global 2>/dev/null | awk '{print $2}' | sed 's/@.*//')
    if [[ ${#devs[@]} -lt 2 ]]; then
        return
    fi

    info "Multi-NIC ARP check (${#devs[@]} IPv4 interfaces: ${devs[*]})..."
    local bad=() all_ig all_an all_rp ig an rp
    all_ig=$(sysctl_val all arp_ignore); all_an=$(sysctl_val all arp_announce); all_rp=$(sysctl_val all rp_filter)
    for dev in "${devs[@]}"; do
        ig=$(sysctl_val "$dev" arp_ignore);   (( all_ig > ig )) && ig=$all_ig
        an=$(sysctl_val "$dev" arp_announce); (( all_an > an )) && an=$all_an
        rp=$(sysctl_val "$dev" rp_filter);    (( all_rp > rp )) && rp=$all_rp
        if (( ig < 1 || an < 2 || rp == 1 )); then
            bad+=("$dev (arp_ignore=$ig arp_announce=$an rp_filter=$rp)")
        fi
    done
    if [[ ${#bad[@]} -eq 0 ]]; then
        ok "  ARP/rp_filter settings OK for multiple NICs"
        echo
        return
    fi
    changed "  NICs answer ARP for each other's addresses / strict reverse-path filter:"
    for dev in "${bad[@]}"; do changed "    - $dev"; done
    CHANGES_FOUND=1
    if [[ "$DRY_RUN" == true ]]; then
        info "  [DRY-RUN] Would write $MULTINIC_SYSCTL_FILE (arp_ignore=1, arp_announce=2, rp_filter=2) and apply it"
    elif [[ "$APPLY" != true ]]; then
        warn "  Run with --apply to set arp_ignore=1, arp_announce=2, rp_filter=2 ($MULTINIC_SYSCTL_FILE)."
    else
        cat > "$MULTINIC_SYSCTL_FILE" <<'SYSCTL'
# Written by update-perfsonar-deployment.sh: several NICs on one host.
# arp_ignore=1: answer ARP only for addresses on the receiving interface.
# arp_announce=2: use the outgoing interface's own address in ARP requests.
# rp_filter=2: loose reverse-path filtering (strict mode breaks source routing).
net.ipv4.conf.all.arp_ignore = 1
net.ipv4.conf.all.arp_announce = 2
net.ipv4.conf.all.rp_filter = 2
SYSCTL
        if sysctl -q -p "$MULTINIC_SYSCTL_FILE"; then
            ok "  ✓ Wrote and applied $MULTINIC_SYSCTL_FILE"
        else
            warn "  sysctl -p $MULTINIC_SYSCTL_FILE failed"
        fi
        if command -v arping >/dev/null 2>&1; then
            local addr
            for dev in "${devs[@]}"; do
                while IFS= read -r addr; do
                    arping -q -U -c 2 -I "$dev" "$addr" >/dev/null 2>&1 || true
                done < <(ip -4 -o addr show dev "$dev" scope global | awk '{print $4}' | cut -d/ -f1)
            done
            ok "  ✓ Sent gratuitous ARPs so neighbours relearn each address's MAC"
        fi
    fi
    echo
}

# --- pSConfig enrollment ----------------------------------------------------
#
# A host whose pSConfig agent has no remote configured looks healthy (pScheduler
# runs, troubleshoot passes) but creates no mesh tasks of its own: it only takes
# part in tests other hosts schedule. psmsu01/psmsu02.aglt2.org ran like this
# for eight months after their install. With --apply, enroll with
# perfSONAR-auto-enroll-psconfig.sh (reverse DNS of the configured addresses).

psconfig_remote_list() {
    if [[ "$DEPLOY_TYPE" == "container" ]]; then
        $RUNTIME exec perfsonar-testpoint psconfig remote list 2>/dev/null
    else
        psconfig remote list 2>/dev/null
    fi
}

check_psconfig_remotes() {
    if [[ "$DEPLOY_TYPE" == "container" ]]; then
        local state
        state=$($RUNTIME inspect -f '{{.State.Status}}' perfsonar-testpoint 2>/dev/null || true)
        [[ "$state" == "running" ]] || return 0
    else
        command -v psconfig >/dev/null 2>&1 || return 0
    fi

    info "Checking pSConfig enrollment..."
    local out n
    if ! out=$(psconfig_remote_list); then
        warn "  Could not run 'psconfig remote list'"
        echo
        return
    fi
    n=$(grep -c '"url"' <<< "$out" || true)
    if [[ "$n" -gt 0 ]]; then
        ok "  pSConfig agent has $n remote(s):"
        grep '"url"' <<< "$out" | sed -e 's/.*"url" *: *"//' -e 's/".*//' -e 's/^/      /'
        echo
        return
    fi

    changed "  pSConfig agent has NO remote configured: this host creates no mesh tests of its own"
    CHANGES_FOUND=1
    local enroll="$TOOLS_DIR/perfSONAR-auto-enroll-psconfig.sh"
    local args=(-y)
    [[ "$DEPLOY_TYPE" == "toolkit" ]] && args+=(--local)
    if [[ "$DRY_RUN" == true ]]; then
        info "  [DRY-RUN] Would run: $enroll ${args[*]}"
    elif [[ "$APPLY" != true ]]; then
        warn "  Run with --apply to enroll (or: $enroll -n -v to preview, then $enroll ${args[*]})."
    elif [[ ! -f "$enroll" ]]; then
        warn "  $enroll not found; enroll manually: psconfig remote add --configure-archives https://psconfig.opensciencegrid.org/pub/auto/<fqdn>"
    elif bash "$enroll" "${args[@]}" 2>&1 | sed 's/^/    /'; then
        n=$(psconfig_remote_list | grep -c '"url"' || true)
        if [[ "$n" -gt 0 ]]; then
            ok "  ✓ Enrolled ($n remote(s))"
        else
            warn "  Enrollment ran but no remote is configured; check reverse DNS of this host's addresses"
        fi
    else
        warn "  Enrollment failed (see above). Manual: psconfig remote add --configure-archives https://psconfig.opensciencegrid.org/pub/auto/<fqdn>"
    fi
    echo
}

# --- Container auto-update (container only) ---------------------------------
#
# perfsonar-auto-update.timer is the one supported update mechanism. Two
# leftovers from older installs are checked:
#   - /usr/local/bin/perfsonar-auto-update.sh differing from tools_scripts.
#     The compose-era copy waits for "Downloaded newer image", which podman
#     never prints, so it pulls images but never restarts the containers.
#   - podman-auto-update.timer enabled (older docs told sites to enable it).
#     Our containers lack the PODMAN_SYSTEMD_UNIT label it needs, so it fails
#     nightly; disabled with --apply unless another container uses it.

check_auto_update() {
    [[ "$DEPLOY_TYPE" == "container" ]] || return 0

    local bin="/usr/local/bin/perfsonar-auto-update.sh"
    local src="$TOOLS_DIR/perfSONAR-auto-update.sh"
    local podman_timer=false
    systemctl is-enabled --quiet podman-auto-update.timer 2>/dev/null && podman_timer=true
    [[ -f "$bin" || "$podman_timer" == true ]] || return 0

    info "Checking container auto-update..."

    if [[ -f "$bin" && -f "$src" ]]; then
        if cmp -s "$src" "$bin"; then
            ok "  $bin is current"
        else
            if grep -qE 'podman-compose pull|Downloaded newer image' "$bin"; then
                changed "  $bin is the compose-era version: it pulls images but never restarts the containers"
            else
                changed "  $bin differs from $src"
            fi
            CHANGES_FOUND=1
            if [[ "$DRY_RUN" == true ]]; then
                info "  [DRY-RUN] Would install $src as $bin"
            elif [[ "$APPLY" != true ]]; then
                warn "  Run with --apply to update it."
            else
                install -m 0755 "$src" "$bin"
                ok "  ✓ Updated $bin"
            fi
        fi
    fi

    if [[ "$podman_timer" == true ]]; then
        local others
        others=$($RUNTIME ps -a --filter label=io.containers.autoupdate --format '{{.Names}}' 2>/dev/null \
            | grep -vxE 'perfsonar-testpoint|certbot' || true)
        if [[ -n "$others" ]]; then
            ok "  podman-auto-update.timer is enabled and used by other containers: $(echo $others)"
        else
            changed "  podman-auto-update.timer is enabled: it fails nightly on the perfSONAR containers (no PODMAN_SYSTEMD_UNIT label) and duplicates perfsonar-auto-update.timer"
            CHANGES_FOUND=1
            if [[ "$DRY_RUN" == true ]]; then
                info "  [DRY-RUN] Would run: systemctl disable --now podman-auto-update.timer"
            elif [[ "$APPLY" != true ]]; then
                warn "  Run with --apply to disable it."
            else
                systemctl disable --now podman-auto-update.timer 2>&1 | sed 's/^/    /'
                systemctl reset-failed podman-auto-update.service 2>/dev/null || true
                ok "  ✓ Disabled podman-auto-update.timer"
            fi
        fi
    fi

    if ! systemctl is-enabled --quiet perfsonar-auto-update.timer 2>/dev/null; then
        warn "  perfsonar-auto-update.timer is not enabled: container images are not updated automatically."
        warn "  Enable it with: $TOOLS_DIR/install-systemd-units.sh --install-dir $BASE_DIR --auto-update"
    fi
    echo
}


# --- Installed helper copies (container only) -------------------------------
# install-systemd-units.sh copies these to /usr/local/bin; keep them in step
# with tools_scripts (see 1.20.0 notes). Only checked where installed.
check_installed_helpers() {
    [[ "$DEPLOY_TYPE" == "container" ]] || return 0
    local pair hbin hsrc header=false
    for pair in "perfsonar-health-monitor.sh:perfSONAR-health-monitor.sh" \
                "perfsonar-host-metrics.sh:perfSONAR-host-metrics.sh"; do
        hbin="/usr/local/bin/${pair%%:*}"
        hsrc="$TOOLS_DIR/${pair#*:}"
        [[ -f "$hbin" && -f "$hsrc" ]] || continue
        [[ "$header" == true ]] || { info "Checking installed helper scripts..."; header=true; }
        if cmp -s "$hsrc" "$hbin"; then
            ok "  $hbin is current"
            continue
        fi
        changed "  $hbin differs from $hsrc"
        CHANGES_FOUND=1
        if [[ "$DRY_RUN" == true ]]; then
            info "  [DRY-RUN] Would install $hsrc as $hbin"
        elif [[ "$APPLY" != true ]]; then
            warn "  Run with --apply to update it."
        else
            install -m 0755 "$hsrc" "$hbin"
            ok "  ✓ Updated $hbin"
        fi
    done
    [[ "$header" == true ]] && echo
    return 0
}

# --- Apache log rotation in the running container (container only) ----------
#
# The image's policy-rc.d blocks the Apache reload in logrotate's postrotate,
# so without copytruncate Apache writes to access.log.1 forever. New containers
# get the fix at start (entrypoint wrapper, or the compose unit's
# ExecStartPost); this fixes a container that is already running, in place.

check_apache_logrotate() {
    [[ "$DEPLOY_TYPE" == "container" ]] || return 0
    local helper="$TOOLS_DIR/perfSONAR-fix-apache-logrotate.sh" state out
    state=$($RUNTIME inspect -f '{{.State.Status}}' perfsonar-testpoint 2>/dev/null || true)
    [[ "$state" == "running" && -f "$helper" ]] || return 0

    info "Checking Apache log rotation in the testpoint container..."
    if out=$(bash "$helper" --check --wait 0 2>&1); then
        ok "  Apache logs rotate (copytruncate; Apache writes to access.log)"
        echo
        return
    fi
    sed -e 's/^[^:]*: //' -e 's/^/    /' <<< "$out"
    changed "  Apache logs in the container are not rotating"
    CHANGES_FOUND=1
    if [[ "$DRY_RUN" == true ]]; then
        info "  [DRY-RUN] Would run: $helper"
    elif [[ "$APPLY" != true ]]; then
        warn "  Run with --apply to fix it in place (no restart)."
    else
        bash "$helper" --wait 0 2>&1 | sed -e 's/^[^:]*: //' -e 's/^/    /'
        if bash "$helper" --check --wait 0 >/dev/null 2>&1; then
            ok "  ✓ Apache log rotation fixed in the running container"
        else
            warn "  Apache log rotation is still not right; see the messages above"
        fi
    fi
    echo
}

# --- Exporter ACLs (toolkit and container) -----------------------------------
#
# /node_exporter and /perfsonar_host_exporter should be limited to loopback
# plus the monitoring networks. Toolkit hosts get an httpd snippet from
# perfSONAR-configure-exporter-acls.sh; versions before 0.2.0 covered only
# /node_exporter/metrics, and their default list had AGLT2 IPv6 as /50, which
# leaves out the subnet of the central monitor (psetf). Container hosts get the
# rules from the OSG image (conf-enabled/osg-exporter-acl.conf).

EXPORTER_ACL_MIN="0.2.0"
EXPORTER_ACL_FILE="/etc/httpd/conf.d/apache-osg-exporter-restrictions.conf"

check_exporter_acls() {
    local helper="$TOOLS_DIR/perfSONAR-configure-exporter-acls.sh"
    if [[ "$DEPLOY_TYPE" == "container" ]]; then
        local state
        state=$($RUNTIME inspect -f '{{.State.Status}}' perfsonar-testpoint 2>/dev/null || true)
        [[ "$state" == "running" ]] || return 0
        info "Checking exporter ACLs in the testpoint container..."
        if $RUNTIME exec perfsonar-testpoint test -f /etc/apache2/conf-enabled/osg-exporter-acl.conf; then
            ok "  Exporter ACLs present in the image (site list: $BASE_DIR/conf/exporter-allow.conf if present)"
        else
            changed "  The running image has no OSG exporter ACL; /node_exporter and /perfsonar_host_exporter may be open"
            CHANGES_FOUND=1
            warn "  Update the testpoint image (perfSONAR-auto-update.sh or --apply), then check again."
        fi
        echo
        return
    fi

    [[ "$DEPLOY_TYPE" == "toolkit" ]] || return 0
    info "Checking exporter ACLs (httpd)..."
    if [[ ! -f "$EXPORTER_ACL_FILE" ]]; then
        warn "  No $EXPORTER_ACL_FILE: the exporters are open to any HTTPS client."
        warn "  If that is not intended, run: $helper --mode toolkit --yes"
        echo
        return
    fi

    local have list
    have=$(sed -n 's/^# Managed by perfSONAR-configure-exporter-acls.sh v\([0-9.]*\).*/\1/p' "$EXPORTER_ACL_FILE" | head -1)
    have=${have:-0}
    if [[ "$(printf '%s\n%s\n' "$EXPORTER_ACL_MIN" "$have" | sort -V | head -1)" == "$EXPORTER_ACL_MIN" ]] \
        && ! grep -q '2001:48a8:68f7::/50' "$EXPORTER_ACL_FILE"; then
        ok "  Exporter ACLs current (written by v$have)"
        echo
        return
    fi

    # The host's own allow-list, without loopback, with the /50 corrected.
    list=$(awk '$1 == "Require" && $2 == "ip" { print $3 }' "$EXPORTER_ACL_FILE" \
        | grep -v -x -E '127\.0\.0\.1|::1' | sed 's|^2001:48a8:68f7::/50$|2001:48a8:68f7::/48|' \
        | awk '!seen[$0]++' | paste -sd, -)
    changed "  Exporter ACLs were written by v$have (need $EXPORTER_ACL_MIN+): they cover only part of /node_exporter or block psetf over IPv6"
    CHANGES_FOUND=1
    if [[ -z "$list" ]]; then
        warn "  Could not read the allow-list from $EXPORTER_ACL_FILE; run $helper --mode toolkit --allowlist \"...\" --yes"
    elif [[ "$DRY_RUN" == true ]]; then
        info "  [DRY-RUN] Would run: $helper --mode toolkit --allowlist \"$list\" --yes"
    elif [[ "$APPLY" != true ]]; then
        warn "  Run with --apply to rewrite them with the same list (no restart; httpd is reloaded)."
    elif [[ ! -x "$helper" ]]; then
        warn "  $helper not found; cannot rewrite the ACLs"
    elif bash "$helper" --mode toolkit --allowlist "$list" --yes 2>&1 | sed -e 's/^[0-9-]* [0-9:]* //' -e '/^CMD/d' -e 's/^/    /'; then
        ok "  ✓ Exporter ACLs rewritten (backup next to $EXPORTER_ACL_FILE)"
    else
        warn "  Rewriting the exporter ACLs failed; see the messages above"
    fi
    echo
}

# --- Orphaned container volumes (container only) ----------------------------
#
# Volumes attached to no container are left behind by units and compose stops
# that removed containers without their anonymous volumes (fixed in
# install-systemd-units.sh 1.6.2 and install-systemd-service.sh 1.1.0). They
# hold old container logs and old pScheduler databases and grow until /var is
# full, which stops PostgreSQL and pScheduler. Report only: removing them
# cannot be undone, so that is left to the administrator.

check_orphaned_volumes() {
    [[ "$DEPLOY_TYPE" == "container" && "$RUNTIME" == "podman" ]] || return 0

    info "Checking for orphaned container volumes..."
    local n root pct
    n=$(podman volume ls -q --filter dangling=true 2>/dev/null | wc -l)
    root=$(podman info --format '{{.Store.GraphRoot}}' 2>/dev/null || echo /var/lib/containers/storage)
    pct=$(df --output=pcent "$root" 2>/dev/null | tail -1 | tr -dc '0-9')
    if [[ "$n" -eq 0 ]]; then
        ok "  No orphaned volumes (container storage filesystem ${pct:-?}% used)"
    else
        local reclaim
        reclaim=$(podman system df --format '{{.Type}}|{{.Reclaimable}}' 2>/dev/null | awk -F'|' '$1 ~ /Volumes/ {print $2}')
        warn "  $n volume(s) are attached to no container${reclaim:+ ($reclaim reclaimable)}; container storage filesystem ${pct:-?}% used"
        warn "  They are old container logs and pScheduler databases left by earlier restarts."
        warn "  Remove them with: podman volume prune   (in-use volumes are kept; cannot be undone)"
    fi
    if [[ -n "$pct" && "$pct" -ge 85 ]]; then
        warn "  Container storage filesystem ($root) is ${pct}% full: PostgreSQL and pScheduler stop when it fills."
    fi
    echo
}

# --- Main ------------------------------------------------------------------

main() {
    ORIGINAL_ARGS=("$@")
    parse_args "$@"
    preflight
    phase1_update_scripts
    maybe_relaunch_if_self_updated
    phase2_update_configs
    fix_stale_service_file
    phase3_update
    fix_container_selinux_labels
    check_letsencrypt
    check_multinic_arp
    check_psconfig_remotes
    check_auto_update
    check_installed_helpers
    check_apache_logrotate
    check_exporter_acls
    check_orphaned_volumes
    fix_dns_resolver
    phase4_restart
    phase5_systemd
    print_summary
}

main "$@"
