#!/usr/bin/env bash
set -euo pipefail

# install_tools_scripts.sh (reverted workflow)
# Purpose: Ensure the perfSONAR testpoint repository is cloned and the tools_scripts
#          directory is present under /opt/perfsonar-tp/tools_scripts.
#
# Version: 1.0.9 - 2026-11-28
#   - Fetch perfSONAR-host-metrics.sh (host metrics for node_exporter's
#     textfile collector, installed by install-systemd-units.sh 1.10.0).
# Version: 1.0.8 - 2026-11-11
#   - Fetch perfSONAR-fix-apache-logrotate.sh (Apache log rotation fix for the
#     testpoint container, used by the compose unit and the updater).
# Version: 1.0.7 - 2026-03-02
#   - Add perfSONAR-configure-exporter-acls.sh to download list for toolkit/container exporter ACL hardening.
# Version: 1.0.6 - 2026-02-27
#   - Add perfSONAR-install-flowd-go.sh to download list for SciTags/flowd-go integration.
# Version: 1.0.5 - 2026-02-26
#   - Add perfSONAR-diagnostic-report.sh to download list.
# Version: 1.0.4 - 2026-02-26
#   - Add perfSONAR-health-monitor.sh to download list.
# Version: 1.0.3 - 2026-02-26
#   - Add update-perfsonar-deployment.sh and node_exporter.defaults to
#     download list so bootstrap provides the full deployment toolkit.
# Version: 1.0.2 - 2026-02-24
# Author: Shawn McKee, University of Michigan
# Acknowledgements: Supported by IRIS-HEP and OSG-LHC

VERSION="1.0.9"
PROG_NAME="$(basename "$0")"

# Check for --version or --help flags
if [ "${1:-}" = "--version" ]; then
    echo "$PROG_NAME version $VERSION"
    exit 0
elif [ "${1:-}" = "--help" ] || [ "${1:-}" = "-h" ]; then
    cat <<EOF
Usage: $PROG_NAME [DEST_ROOT] [--version|--help]

Downloads perfSONAR helper scripts and tools to the specified directory.
Optionally clones the perfSONAR testpoint repository if not already present.

Arguments:
  DEST_ROOT    Destination directory (default: /opt/perfsonar-tp)

Options:
  --version    Show version information
  --help, -h   Show this help message

Downloads:
  - perfSONAR helper scripts (check-deps.sh, perfSONAR-pbr-nm.sh, etc.)
  - Docker compose templates
  - Documentation files (README.md, etc.)

Exit codes:
  0 - Success
  1 - Download or installation error
EOF
    exit 0
fi

DEST_ROOT=${1:-/opt/perfsonar-tp}
TP_REPO_URL="https://github.com/perfsonar/testpoint.git"
TOOLS_SRC="https://raw.githubusercontent.com/osg-htc/networking/master/docs/perfsonar/tools_scripts"

echo "[INFO] Target root: $DEST_ROOT"
mkdir -p "$DEST_ROOT"

if [ -d "$DEST_ROOT" ] && [ "$(ls -A "$DEST_ROOT" 2>/dev/null || true)" != "" ]; then
  # Destination exists and is not empty. If it's a git checkout, update it;
  # otherwise use the existing tree and continue fetching helpers from the
  # docs tree. This avoids warning messages when users pass an existing
  # non-empty directory (for example an RPM install path).
  if [ -d "$DEST_ROOT/.git" ]; then
    echo "[INFO] Destination $DEST_ROOT exists and appears to be a git repo; attempting a shallow update..."
    GIT_TERMINAL_PROMPT=0 git -C "$DEST_ROOT" fetch --depth=1 origin master >/dev/null 2>&1 || true
    GIT_TERMINAL_PROMPT=0 git -C "$DEST_ROOT" reset --hard origin/master >/dev/null 2>&1 || true
  else
    echo "[INFO] Destination $DEST_ROOT exists and is not empty; using existing contents and fetching helpers from docs tree."
  fi
else
  echo "[INFO] Cloning perfSONAR testpoint repository (non-interactive shallow clone)..."
  # Prevent git from prompting interactively for credentials. If the clone
  # fails (for example if the repo is private or network-restricted), fall
  # back to creating the destination directory and continue fetching helper
  # scripts from the docs tree (these are fetched below via raw.githubusercontent).
  GIT_TERMINAL_PROMPT=0 git clone --depth 1 "$TP_REPO_URL" "$DEST_ROOT" || {
    echo "[WARN] git clone failed or would prompt for credentials; creating empty $DEST_ROOT and continuing with helper downloads."
    mkdir -p "$DEST_ROOT"
  }
fi

TOOLS_DIR="$DEST_ROOT/tools_scripts"
mkdir -p "$TOOLS_DIR"

files=(
    # core helpers and installers
    check-deps.sh
    check-perfsonar-dns.sh
    perfSONAR-pbr-nm.sh
    perfSONAR-install-nftables.sh
    perfSONAR-update-lsregistration.sh
    perfSONAR-auto-enroll-psconfig.sh
    perfSONAR-auto-update.sh
    perfSONAR-health-monitor.sh
    perfSONAR-host-metrics.sh
    perfSONAR-fix-apache-logrotate.sh
    perfSONAR-diagnostic-report.sh
    perfSONAR-install-flowd-go.sh
    perfSONAR-configure-exporter-acls.sh
    seed_testpoint_host_dirs.sh
    update-perfsonar-deployment.sh
    perfSONAR-orchestrator.sh
    install_tools_scripts.sh
    install-systemd-service.sh
    install-systemd-units.sh

    # perfSONAR utilities
    # tooling added recently
    fasterdata-tuning.sh
    repair-state-json.sh

    # SSL certificate helpers
    patch_apache_ssl_for_letsencrypt.sh
    configure-toolkit-letsencrypt.sh
    testpoint-entrypoint-wrapper.sh
    certbot-deploy-hook.sh

    # compose examples / templates
    docker-compose.testpoint.yml
    docker-compose.testpoint-le.yml
    docker-compose.testpoint-le-auto.yml

    # host configuration files (non-executable)
    node_exporter.defaults

    # docs / README (keep primary README only)
    README.md
)

echo "[INFO] Fetching helper files into $TOOLS_DIR"
for f in "${files[@]}"; do
  dst="$TOOLS_DIR/$(basename "$f")"
  echo "  - $f"
  if curl -fsSL "$TOOLS_SRC/$f" -o "$dst" 2>/dev/null; then
    :
  else
    echo "[WARN] Failed to fetch $f; continuing."
    rm -f "$dst"
  fi
  # also attempt to fetch an accompanying .sha256 when present (suppress curl stderr)
  if curl -fsSL "$TOOLS_SRC/$f.sha256" -o "$dst.sha256" 2>/dev/null; then
    :
  else
    rm -f "$dst.sha256" 2>/dev/null || true
  fi
done

# Make shell scripts executable where appropriate
sh_files=("$TOOLS_DIR"/*.sh)
if [ -e "${sh_files[0]:-}" ]; then
  chmod 0755 "$TOOLS_DIR"/*.sh || true
fi

# Note: The script `perfSONAR-extract-lsregistration.sh` was deprecated and is
# intentionally not included in the fetched helpers. See
# docs/perfsonar/tools_scripts/DEPRECATION.md for details and migration
# instructions.

chmod 0755 "$TOOLS_DIR"/*.sh || true

echo "[INFO] Bootstrap complete. Testpoint root: $DEST_ROOT; scripts in $TOOLS_DIR"
