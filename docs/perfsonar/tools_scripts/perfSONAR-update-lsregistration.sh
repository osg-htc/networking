#!/usr/bin/env bash
# Combined lsregistration helper
# Version: 1.2.1 - 2026-12-12
#   - multi-nic: a NIC's public IPv6 address is now also a host_name of its
#     <host>, next to the IPv4 address and DNS name. It was only listed in the
#     <service> blocks, so the Lookup Service host record (host-name) showed
#     IPv4 only and pwa-next/psetf saw dual-stack testpoints as IPv4-only
#     (argus-l2/t2.net2.mghpcc.org). Private IPv6 addresses (ULA, link-local,
#     loopback) are left out unless --allow-internal 1.
# Version: 1.2.0 - 2026-11-28
#   - When the container bind-mounts lsregistrationdaemon.conf from the host
#     (install-systemd-units.sh >= 1.9.0 does, so LS settings survive container
#     restarts), write the host file in place instead of 'podman cp'. A
#     single-file bind mount cannot be replaced, and a copy into the container
#     alone would be lost at the next restart.
# Version: 1.1.0 - 2026-11-20
#   - New 'multi-nic' command: register one Lookup Service host per public NIC,
#     from /etc/perfSONAR-multi-nic-config.conf (written by perfSONAR-pbr-nm.sh).
#     By default the daemon autodiscovers ONE primary address, so a host with
#     several perfSONAR NICs/FQDNs registers under only one of them (which one
#     can change), and the other FQDNs never appear in the Lookup Service or PWA.
#   - Define restart_lsregistration_local/_container. They were called since 1.0.1
#     but never defined, so update/create/restore aborted after writing the file.
# Version: 1.0.4 - 2026-10-20
#   - Container modes must run as root: the testpoint runs under root's
#     podman, and a normal user's 'podman ps' never lists it (UTA saw
#     "Container 'perfsonar-testpoint' not found" while the service was
#     running). Stop early with a clear message instead.
#   - Prefer podman over docker when both exist (podman-docker's 'docker'
#     wrapper only adds the "Emulate Docker CLI" notice).
# Version: 1.0.3 - 2026-10-19
#   - When the container does not exist, say how to check the testpoint service
#     instead of only "Container ... not found".
# Version: 1.0.2
# Author: Shawn McKee, University of Michigan
# Acknowledgements: Supported by IRIS-HEP and OSG-LHC
# Supports: save, restore, create, update, extract, multi-nic
# Works against a container (docker|podman) or local filesystem.

set -euo pipefail
IFS=$'\n\t'

PROG_NAME=$(basename "$0")

DEFAULT_CONTAINER="perfsonar-testpoint"
DEFAULT_CONF_PATH="/etc/perfsonar/lsregistrationdaemon.conf"

# Global defaults
CONTAINER="$DEFAULT_CONTAINER"
ENGINE="auto"   # auto|docker|podman
CONF_PATH="$DEFAULT_CONF_PATH"
DRY_RUN=false
NO_RESTART=false
LOCAL_MODE=false

# Common fields
SITE_NAME=""
DOMAIN=""
PROJECTS=()
CITY=""
REGION=""
COUNTRY=""
ZIP=""
LATITUDE=""
LONGITUDE=""
LS_INSTANCE=""
LS_LEASE_DURATION=""
CHECK_INTERVAL=""
ALLOW_INTERNAL=""
ADMIN_NAME=""
ADMIN_EMAIL=""
NIC_CONF="/etc/perfSONAR-multi-nic-config.conf"

usage() {
	cat <<EOF
Usage: $PROG_NAME <command> [OPTIONS]

Commands:
	save    --output FILE       Save current lsregistrationdaemon.conf to FILE (raw conf; recommended suffix: .conf)
	restore --input FILE        Restore FILE into target (container or local)
	create  --input FILE|--build Build a fresh conf from options and install
	update  [options]           Update existing conf in-place (fields below)
	extract --output FILE       Produce a self-contained, executable restore script (recommended suffix: .sh)
	multi-nic [--nic-conf FILE] Register one Lookup Service host per public NIC (multi-NIC hosts).
	                            Reads NIC_NAMES/NIC_IPV4_ADDRS/NIC_IPV6_ADDRS/DEFAULT_ROUTE_NIC from FILE
	                            (default: /etc/perfSONAR-multi-nic-config.conf). Each NIC needs a
	                            reverse-DNS name that resolves back to its IPv4 address.

Global options:
	--container NAME            Container name (default: $DEFAULT_CONTAINER)
	--engine [auto|docker|podman]
	--conf PATH                 Path to lsregistrationdaemon.conf (default: $DEFAULT_CONF_PATH)
	--local                     Operate on local filesystem instead of container
	--dry-run                   Show actions but do not write back
	--no-restart                Do not attempt to restart lsregistration daemon after write

Fields (used by create/update):
	--site-name STR
	--domain STR
	--project STR               (may be repeated)
	--city STR
	--region STR
	--country STR
	--zip STR
	--latitude NUM
	--longitude NUM
	--ls-instance URL
	--ls-lease-duration SEC
	--check-interval SEC
	--allow-internal 0|1
	--admin-name STR
	--admin-email STR

Examples:
	# Update fields in container
	$PROG_NAME update --site-name "Acme" --domain example.org --project OSG

	# Save conf to local file
	$PROG_NAME save --output ./lsreg.conf

	# Create a fresh conf from fields and install into container
	$PROG_NAME create --site-name "Acme" --domain example.org --project OSG

	# Multi-NIC host: preview, then apply, one LS host record per public NIC
	$PROG_NAME multi-nic --dry-run
	$PROG_NAME multi-nic

	# Produce a self-contained restore script for host use
	$PROG_NAME extract --output restore-lsreg.sh  # produces an executable script that writes to /etc/perfsonar/lsregistrationdaemon.conf and tries to fix SELinux labels

EOF
}

log() { printf '%s %s\n' "$(date +'%F %T')" "$*"; }

need_cmd() { command -v "$1" >/dev/null 2>&1 || { echo "Missing required command: $1" >&2; exit 2; }; }

try_restorecon_local() {
	local path=$1
	if command -v restorecon >/dev/null 2>&1; then
		if restorecon -v "$path" >/dev/null 2>&1; then
			log "restorecon applied to $path"
		else
			log "restorecon attempted for $path (command returned non-zero)"
		fi
	else
		log "restorecon not available on host; skipping SELinux relabel"
	fi
}

try_restorecon_container() {
	local eng=$1 name=$2 path=$3
	# Check if restorecon exists in the container and attempt it if present
	if exec_in_container "$eng" "$name" sh -c 'command -v restorecon >/dev/null 2>&1' >/dev/null 2>&1; then
		exec_in_container "$eng" "$name" restorecon -v "$path" >/dev/null 2>&1 || true
		log "restorecon applied inside container to $path"
	else
		log "restorecon not available inside container; skipping SELinux relabel"
	fi
}

pick_engine() {
	if [[ "$ENGINE" == "docker" || "$ENGINE" == "podman" ]]; then
		echo "$ENGINE"; return 0
	fi
	if [[ $(id -u) -ne 0 ]]; then
		echo "Run this as root (sudo -i, or prefix with sudo)." >&2
		echo "The perfsonar-testpoint container runs under root's podman; as $(id -un), podman only sees your own containers." >&2
		exit 1
	fi
	if command -v podman >/dev/null 2>&1 && podman ps >/dev/null 2>&1; then
		echo podman; return 0
	fi
	if command -v docker >/dev/null 2>&1 && docker ps >/dev/null 2>&1; then
		echo docker; return 0
	fi
	echo "No container engine found (docker/podman)" >&2
	exit 2
}

# The container does not exist (not even stopped): explain where to look.
container_missing() {
	local name=$1
	echo "Container '$name' not found." >&2
	echo "This script edits the configuration inside the running testpoint container, so deploy it first." >&2
	if systemctl cat perfsonar-testpoint.service >/dev/null 2>&1; then
		echo "perfsonar-testpoint.service is $(systemctl is-active perfsonar-testpoint.service 2>/dev/null || true); check:" >&2
		echo "  systemctl status perfsonar-testpoint.service --no-pager" >&2
		echo "  journalctl -u perfsonar-testpoint.service -n 50 --no-pager" >&2
	else
		echo "No perfsonar-testpoint.service unit exists: the deployment step (orchestrator Step 8 or install guide Step 5) has not run." >&2
	fi
	exit 1
}

container_exists() {
	local eng=$1 name=$2
	if [[ $eng == docker ]]; then
		docker ps -a --format '{{.Names}}' | grep -Fxq "$name"
	else
		podman ps -a --format '{{.Names}}' | grep -Fxq "$name"
	fi
}

copy_from_container() {
	local eng=$1 name=$2 src=$3 dst=$4
	if [[ $eng == docker ]]; then
		docker cp "$name:$src" "$dst"
	else
		podman cp "$name:$src" "$dst"
	fi
}

# Host path bind-mounted at $dst in the container, or nothing.
container_mount_source() {
	local eng=$1 name=$2 dst=$3
	"$eng" inspect "$name" --format '{{range .Mounts}}{{.Destination}}|{{.Source}}{{"\n"}}{{end}}' 2>/dev/null \
		| awk -F'|' -v d="$dst" '$1 == d && !found { print $2; found = 1 }' || true
}

copy_to_container() {
	local eng=$1 name=$2 src=$3 dst=$4 host
	host=$(container_mount_source "$eng" "$name" "$dst")
	if [[ -n "$host" && -f "$host" ]]; then
		# Rewrite in place: keeps the inode the container sees, and the change
		# persists on the host.
		cat "$src" > "$host"
		log "Wrote $host (mounted at $dst in $name)"
		return 0
	fi
	if [[ $eng == docker ]]; then
		docker cp "$src" "$name:$dst"
	else
		podman cp "$src" "$name:$dst"
	fi
}

exec_in_container() {
	local eng=$1 name=$2
	shift 2
	if [[ $eng == docker ]]; then
		docker exec "$name" "$@"
	else
		podman exec "$name" "$@"
	fi
}

# Restart helpers (called by restore/update/create/multi-nic since v1.0.1, but never
# defined until v1.1.0: those commands wrote the file and then aborted with
# "command not found"). Unit name differs: perfsonar-lsregistrationdaemon (5.x RPM and
# testpoint image) vs lsregistrationdaemon (older); fall back to SIGHUP.
LSREG_RESTART_CMD='systemctl restart perfsonar-lsregistrationdaemon 2>/dev/null || systemctl restart lsregistrationdaemon 2>/dev/null || pkill -HUP -f lsregistrationdaemon'

restart_lsregistration_local() {
	log "Restarting lsregistrationdaemon on host"
	if ! bash -c "$LSREG_RESTART_CMD"; then
		log "WARNING: could not restart lsregistrationdaemon; restart it by hand"
		return 0
	fi
}

restart_lsregistration_container() {
	local eng=$1 name=$2
	log "Restarting lsregistrationdaemon inside container $name"
	if ! exec_in_container "$eng" "$name" bash -c "$LSREG_RESTART_CMD"; then
		log "WARNING: could not restart lsregistrationdaemon in $name; run: $eng exec $name systemctl restart perfsonar-lsregistrationdaemon"
		return 0
	fi
}

make_workdir() {
	mktemp -d
}

append_header_once() {
	local file=$1
	local hdr='# --- Updated by perfSONAR lsregistration helper ---'
	if ! grep -Fq "$hdr" "$file"; then
		printf '\n%s\n' "$hdr" >> "$file"
	fi
}

upsert_kv() {
	local file=$1 key=$2 val=$3
	[[ -z "$val" ]] && return 0
	sed -i -E "/^\s*${key}\b/d" "$file"
	append_header_once "$file"
	printf '%s %s\n' "$key" "$val" >> "$file"
}

set_projects_in_file() {
	local file=$1; shift
	local -a items=("$@")
	[[ ${#items[@]} -eq 0 ]] && return 0
	sed -i -E '/^\s*site_project\b/d' "$file"
	# de-dup and preserve order
	declare -A seen=()
	for p in "${items[@]}"; do
		[[ -n "${p// /}" ]] || continue
		if [[ -z "${seen[$p]:-}" ]]; then
			echo "site_project $p" >> "$file"
			seen[$p]=1
		fi
	done
}

set_admin_block_in_file() {
	local file=$1 name=$2 mail=$3
	[[ -z "$name" || -z "$mail" ]] && return 0
	awk 'BEGIN{skip=0} /^<administrator>/{skip=1; next} /^<\/administrator>/{skip=0; next} skip==0{print}' "$file" > "$file.tmp" && mv "$file.tmp" "$file"
	append_header_once "$file"
	cat >> "$file" <<EOF
<administrator>
		name      $name
		email     $mail
</administrator>
EOF
}

do_save() {
	local outpath="${OUT_PATH:-}" workdir
	if [[ -z "$outpath" ]]; then echo "--output is required for save" >&2; exit 1; fi
	workdir=$(make_workdir)
	trap 'rm -rf "$workdir"' RETURN
	local tmp="$workdir/lsregistrationdaemon.conf"
	if [[ "$LOCAL_MODE" == true ]]; then
		cp -a "$CONF_PATH" "$tmp"
	else
		ENG=$(pick_engine)
		need_cmd "$ENG"
		container_exists "$ENG" "$CONTAINER" || container_missing "$CONTAINER"
		copy_from_container "$ENG" "$CONTAINER" "$CONF_PATH" "$tmp"
	fi
	cp -a "$tmp" "$outpath"
	log "Saved conf to $outpath"
}

do_restore() {
	local inpath="${IN_PATH:-}" workdir
	if [[ -z "$inpath" ]]; then echo "--input is required for restore" >&2; exit 1; fi
	if [[ ! -f "$inpath" ]]; then echo "Input file not found: $inpath" >&2; exit 1; fi
	workdir=$(make_workdir)
	trap 'rm -rf "$workdir"' RETURN
	local tmp="$workdir/lsregistrationdaemon.conf"
	cp -a "$inpath" "$tmp"
	if [[ "$DRY_RUN" == true ]]; then log "Dry-run: would restore $inpath to target"; return 0; fi
	if [[ "$LOCAL_MODE" == true ]]; then
		log "Writing $inpath to $CONF_PATH"
		cp -a "$tmp" "$CONF_PATH"
		# If SELinux is enabled the restored file may need relabeling
		try_restorecon_local "$CONF_PATH" || true
		if [[ "$NO_RESTART" != true ]]; then
			log "Restarting lsregistrationdaemon on host (best-effort)"
			restart_lsregistration_local
		fi
	else
		ENG=$(pick_engine)
		need_cmd "$ENG"
		container_exists "$ENG" "$CONTAINER" || container_missing "$CONTAINER"
		copy_to_container "$ENG" "$CONTAINER" "$tmp" "$CONF_PATH"
		# Attempt to relabel in-container if necessary
		try_restorecon_container "$ENG" "$CONTAINER" "$CONF_PATH" || true
		if [[ "$NO_RESTART" != true ]]; then
			log "Restarting lsregistrationdaemon inside container (best-effort)"
			restart_lsregistration_container "$ENG" "$CONTAINER"
		fi
	fi
	log "Restore complete"
}

do_update() {
	# Copy out, mutate, copy back
		local workdir
		workdir=$(make_workdir)
		trap 'rm -rf "$workdir"' RETURN
	local tmp="$workdir/lsregistrationdaemon.conf"
	local orig="$workdir/lsregistrationdaemon.conf.orig"
	if [[ "$LOCAL_MODE" == true ]]; then
		cp -a "$CONF_PATH" "$tmp"
	else
		ENG=$(pick_engine)
		need_cmd "$ENG"
		container_exists "$ENG" "$CONTAINER" || container_missing "$CONTAINER"
		copy_from_container "$ENG" "$CONTAINER" "$CONF_PATH" "$tmp"
	fi
	cp -a "$tmp" "$orig"

	upsert_kv "$tmp" site_name "$SITE_NAME"
	upsert_kv "$tmp" domain "$DOMAIN"
	set_projects_in_file "$tmp" "${PROJECTS[@]:-}"
	upsert_kv "$tmp" city "$CITY"
	upsert_kv "$tmp" region "$REGION"
	upsert_kv "$tmp" country "$COUNTRY"
	upsert_kv "$tmp" zip_code "$ZIP"
	upsert_kv "$tmp" latitude "$LATITUDE"
	upsert_kv "$tmp" longitude "$LONGITUDE"
	upsert_kv "$tmp" ls_instance "$LS_INSTANCE"
	upsert_kv "$tmp" ls_lease_duration "$LS_LEASE_DURATION"
	upsert_kv "$tmp" check_interval "$CHECK_INTERVAL"
	upsert_kv "$tmp" allow_internal_addresses "$ALLOW_INTERNAL"
	set_admin_block_in_file "$tmp" "$ADMIN_NAME" "$ADMIN_EMAIL"

	if command -v diff >/dev/null 2>&1; then
		if ! diff -u "$orig" "$tmp" >/dev/null 2>&1; then
			log "Changes to be applied:"
			diff -u "$orig" "$tmp" || true
		else
			log "No changes detected."
			return 0
		fi
	fi

	if [[ "$DRY_RUN" == true ]]; then
		log "Dry-run: not copying updated file back."
		return 0
	fi

	if [[ "$LOCAL_MODE" == true ]]; then
		log "Writing updated file to $CONF_PATH"
		cp -a "$tmp" "$CONF_PATH"
		# If SELinux is enabled the updated file may need relabeling
		try_restorecon_local "$CONF_PATH" || true
		if [[ "$NO_RESTART" != true ]]; then
			log "Restarting lsregistrationdaemon on host (best-effort)"
			restart_lsregistration_local
		fi
	else
		log "Copying updated file back to container"
		copy_to_container "$ENG" "$CONTAINER" "$tmp" "$CONF_PATH"
		# Attempt to relabel in-container if necessary
		try_restorecon_container "$ENG" "$CONTAINER" "$CONF_PATH" || true
		if [[ "$NO_RESTART" != true ]]; then
			log "Restarting lsregistrationdaemon inside container (best-effort)"
			restart_lsregistration_container "$ENG" "$CONTAINER"
		fi
	fi
	log "Update complete"
}

do_create() {
	# Build a minimal conf from provided fields and install (similar to restore)
		local workdir
		workdir=$(make_workdir)
		trap 'rm -rf "$workdir"' RETURN
	local tmp="$workdir/lsregistrationdaemon.conf"
	# Start from empty or a small header
	cat > "$tmp" <<EOF
# perfSONAR lsregistrationdaemon.conf generated by $PROG_NAME on $(date)
EOF
	upsert_kv "$tmp" site_name "$SITE_NAME"
	upsert_kv "$tmp" domain "$DOMAIN"
	set_projects_in_file "$tmp" "${PROJECTS[@]:-}"
	upsert_kv "$tmp" city "$CITY"
	upsert_kv "$tmp" region "$REGION"
	upsert_kv "$tmp" country "$COUNTRY"
	upsert_kv "$tmp" zip_code "$ZIP"
	upsert_kv "$tmp" latitude "$LATITUDE"
	upsert_kv "$tmp" longitude "$LONGITUDE"
	upsert_kv "$tmp" ls_instance "$LS_INSTANCE"
	upsert_kv "$tmp" ls_lease_duration "$LS_LEASE_DURATION"
	upsert_kv "$tmp" check_interval "$CHECK_INTERVAL"
	upsert_kv "$tmp" allow_internal_addresses "$ALLOW_INTERNAL"
	set_admin_block_in_file "$tmp" "$ADMIN_NAME" "$ADMIN_EMAIL"

	if [[ "$DRY_RUN" == true ]]; then
		log "Dry-run: would write created conf:\n"; sed -n '1,200p' "$tmp"
		return 0
	fi

	if [[ "$LOCAL_MODE" == true ]]; then
		cp -a "$tmp" "$CONF_PATH"
		# If SELinux is enabled the created file may need relabeling
		try_restorecon_local "$CONF_PATH" || true
		if [[ "$NO_RESTART" != true ]]; then
			log "Restarting lsregistrationdaemon on host (best-effort)"
			restart_lsregistration_local
		fi
	else
		ENG=$(pick_engine)
		need_cmd "$ENG"
		container_exists "$ENG" "$CONTAINER" || container_missing "$CONTAINER"
		copy_to_container "$ENG" "$CONTAINER" "$tmp" "$CONF_PATH"
		# Attempt to relabel in-container if necessary
		try_restorecon_container "$ENG" "$CONTAINER" "$CONF_PATH" || true
		if [[ "$NO_RESTART" != true ]]; then
			restart_lsregistration_container "$ENG" "$CONTAINER"
		fi
	fi
	log "Create/install complete"
}

is_private_ipv4() {
	case "$1" in
		10.*|192.168.*|127.*|169.254.*) return 0;;
		172.1[6-9].*|172.2[0-9].*|172.3[0-1].*) return 0;;
	esac
	return 1
}

# ULA (fc00::/7), link-local (fe80::/10) and loopback IPv6 addresses.
is_private_ipv6() {
	local a=${1,,}
	a=${a%%/*}
	case "$a" in
		fc*|fd*|fe8*|fe9*|fea*|feb*|::1) return 0;;
	esac
	return 1
}

# Reverse-resolve IP to a name and require the name to resolve back to the IP.
verified_fqdn_for() {
	local ip=$1 name
	name=$(getent hosts "$ip" | awk 'NR==1{print $2}')
	[[ -n "$name" ]] || return 1
	getent ahostsv4 "$name" | awk '{print $1}' | grep -qx "$ip" || return 1
	printf '%s\n' "${name%.}"
}

# generate_multinic_conf IN OUT NICCONF
# Keeps everything outside <site>...</site> and the site-level keys, and replaces
# the <host> blocks with one host per public NIC. The <service> blocks of the
# first existing <host> are copied into every new host, with explicit addresses.
generate_multinic_conf() {
	local in=$1 out=$2 nicconf=$3
	[[ -r "$nicconf" ]] || { echo "Cannot read $nicconf (run perfSONAR-pbr-nm.sh --generate-config-auto first)" >&2; return 2; }
	local NIC_NAMES=() NIC_IPV4_ADDRS=() NIC_IPV6_ADDRS=() DEFAULT_ROUTE_NIC=""
	# shellcheck disable=SC1090
	source "$nicconf"
	grep -q '^[[:space:]]*<site>' "$in" || { echo "No <site> block in $in" >&2; return 2; }

	local workdir
	workdir=$(dirname "$out")
	# 1. service blocks of the first <host> (without address lines we may have added before)
	awk '
		/^[[:space:]]*<site>/ {insite=1}
		insite && /^[[:space:]]*<host>/ {hostn++; inhost=1; next}
		inhost && /^[[:space:]]*<\/host>/ {inhost=0; next}
		inhost && hostn==1 && /^[[:space:]]*<service>/ {insvc=1}
		insvc && !/^[[:space:]]*(address|autodiscover_addresses)[[:space:]]/ {print}
		insvc && /^[[:space:]]*<\/service>/ {insvc=0}
	' "$in" > "$workdir/services.txt"
	[[ -s "$workdir/services.txt" ]] || { echo "No <service> blocks found in the first <host> of $in" >&2; return 2; }

	# 2. NIC order: default-route NIC first, then the file order
	local -a order=()
	local i
	for i in "${!NIC_NAMES[@]}"; do [[ "${NIC_NAMES[$i]}" == "$DEFAULT_ROUTE_NIC" ]] && order+=("$i"); done
	for i in "${!NIC_NAMES[@]}"; do [[ "${NIC_NAMES[$i]}" != "$DEFAULT_ROUTE_NIC" ]] && order+=("$i"); done

	# 3. one <host> per public NIC
	local hosts="$workdir/hosts.txt" n=0 nic v4 v6 fqdn
	: > "$hosts"
	for i in "${order[@]}"; do
		nic=${NIC_NAMES[$i]}; v4=${NIC_IPV4_ADDRS[$i]:--}; v6=${NIC_IPV6_ADDRS[$i]:--}
		[[ "$v4" == "-" || -z "$v4" ]] && { log "multi-nic: skip $nic (no IPv4 address)"; continue; }
		if is_private_ipv4 "$v4" && [[ "$ALLOW_INTERNAL" != 1 ]]; then log "multi-nic: skip $nic ($v4 is private)"; continue; fi
		if ! fqdn=$(verified_fqdn_for "$v4"); then
			echo "multi-nic: $nic $v4 has no reverse-DNS name that resolves back to it; fix DNS first" >&2; return 3
		fi
		[[ "$v6" == "-" || -z "$v6" ]] && v6="-"
		if [[ "$v6" != "-" ]] && is_private_ipv6 "$v6" && [[ "$ALLOW_INTERNAL" != 1 ]]; then
			log "multi-nic: $nic: leaving out private IPv6 $v6"; v6="-"
		fi
		if [[ "$v6" != "-" ]]; then log "multi-nic: $nic -> $fqdn ($v4 $v6)"; else log "multi-nic: $nic -> $fqdn ($v4)"; fi
		{
			printf '    # %s %s (generated by %s multi-nic from %s)\n' "$nic" "$fqdn" "$PROG_NAME" "$nicconf"
			printf '    <host>\n        is_local                   1\n        autodiscover               1\n        autodiscover_interfaces    0\n'
			printf '        host_name                  %s\n' "$v4"
			if [[ "$v6" != "-" ]]; then printf '        host_name                  %s\n' "$v6"; fi
			printf '        host_name                  %s\n' "$fqdn"
			printf '        <interface>\n            is_local     1\n            autodiscover 1\n            if_name      %s\n        </interface>\n' "$nic"
			awk -v fq="$fqdn" -v a4="$v4" -v a6="$v6" '
				{print}
				/^[[:space:]]*<service>/ {
					print "            autodiscover_addresses 0"
					print "            address " fq
					print "            address " a4
					if (a6 != "-" && a6 != "") print "            address " a6
				}' "$workdir/services.txt"
			printf '    </host>\n'
		} >> "$hosts"
		n=$((n+1))
	done
	(( n > 0 )) || { echo "multi-nic: no public NIC found in $nicconf" >&2; return 3; }

	# 4. rebuild: keep text outside <site> and site-level lines; replace all <host> blocks
	awk -v hostsfile="$hosts" '
		/^[[:space:]]*<site>/ {insite=1; print; next}
		insite && /^[[:space:]]*<host>/ {inhost=1; next}
		inhost && /^[[:space:]]*<\/host>/ {inhost=0; next}
		inhost {next}
		insite && /^[[:space:]]*# .*generated by .* multi-nic from/ {next}
		insite && /^[[:space:]]*<\/site>/ {while ((getline l < hostsfile) > 0) print l; insite=0; print; next}
		{print}
	' "$in" > "$out"
	log "multi-nic: $n host(s) written"
}

do_multinic() {
	local workdir
	workdir=$(make_workdir)
	trap 'rm -rf "$workdir"' RETURN
	local tmp="$workdir/lsregistrationdaemon.conf" orig="$workdir/lsregistrationdaemon.conf.orig"
	if [[ "$LOCAL_MODE" == true ]]; then
		cp -a "$CONF_PATH" "$orig"
	else
		ENG=$(pick_engine)
		need_cmd "$ENG"
		container_exists "$ENG" "$CONTAINER" || container_missing "$CONTAINER"
		copy_from_container "$ENG" "$CONTAINER" "$CONF_PATH" "$orig"
	fi
	generate_multinic_conf "$orig" "$tmp" "$NIC_CONF" || return $?
	if diff -u "$orig" "$tmp" >/dev/null 2>&1; then log "No changes detected."; return 0; fi
	log "Changes to be applied:"; diff -u "$orig" "$tmp" || true
	if [[ "$DRY_RUN" == true ]]; then log "Dry-run: not writing."; return 0; fi
	if [[ "$LOCAL_MODE" == true ]]; then
		cp -a "$tmp" "$CONF_PATH"; try_restorecon_local "$CONF_PATH" || true
		[[ "$NO_RESTART" == true ]] || restart_lsregistration_local
	else
		copy_to_container "$ENG" "$CONTAINER" "$tmp" "$CONF_PATH"
		try_restorecon_container "$ENG" "$CONTAINER" "$CONF_PATH" || true
		[[ "$NO_RESTART" == true ]] || restart_lsregistration_container "$ENG" "$CONTAINER"
		log "NOTE: $CONF_PATH is not bind-mounted in the standard testpoint compose files;"
		log "      a container re-create (auto-update) restores the image default. Re-run after updates,"
		log "      or bind-mount it (see multiple-nic-guidance.md)."
	fi
	log "multi-nic complete"
}

do_extract() {
	local out="${OUT_PATH:-}" workdir
	if [[ -z "$out" ]]; then echo "--output is required for extract" >&2; exit 1; fi
	workdir=$(make_workdir)
	trap 'rm -rf "$workdir"' RETURN
	local tmp="$workdir/lsregistrationdaemon.conf"
	if [[ "$LOCAL_MODE" == true ]]; then
		cp -a "$CONF_PATH" "$tmp"
	else
		ENG=$(pick_engine)
		need_cmd "$ENG"
		container_exists "$ENG" "$CONTAINER" || container_missing "$CONTAINER"
		copy_from_container "$ENG" "$CONTAINER" "$CONF_PATH" "$tmp"
	fi
	# Emit a self-contained restore script that writes the conf to /etc/perfsonar/lsregistrationdaemon.conf
	cat > "$out" <<'SCRIPT_EOF'
#!/usr/bin/env bash
set -euo pipefail
IFS=$'\n\t'
CONF_PATH="/etc/perfsonar/lsregistrationdaemon.conf"
TMPFILE=$(mktemp)
cat > "$TMPFILE" <<'CONF_CONTENT'
SCRIPT_EOF
	cat "$tmp" >> "$out"
	printf '\n' >> "$out"
	cat >> "$out" <<'SCRIPT_EOF'
CONF_CONTENT

cp "$TMPFILE" "$CONF_PATH"
rm -f "$TMPFILE"
# Attempt to fix SELinux labels if possible (no-op if not enabled)
if command -v restorecon >/dev/null 2>&1; then
    restorecon -v "$CONF_PATH" || true
fi
if command -v systemctl >/dev/null 2>&1; then
    systemctl restart perfsonar-lsregistrationdaemon 2>/dev/null || systemctl restart lsregistrationdaemon 2>/dev/null || systemctl try-restart perfsonar-lsregistrationdaemon 2>/dev/null || systemctl try-restart lsregistrationdaemon 2>/dev/null || true
else
    pkill -HUP -f lsregistrationdaemon || true
fi
SCRIPT_EOF
	chmod a+x "$out"
	log "Wrote self-contained restore script to $out"
}

# CLI parsing: first arg is command
if [[ $# -lt 1 ]]; then usage; exit 1; fi
CMD="$1"; shift

OUT_PATH="" IN_PATH=""

while [[ $# -gt 0 ]]; do
	case "$1" in
		--help|-h) usage; exit 0;;
		--container) CONTAINER="$2"; shift 2;;
		--engine) ENGINE="$2"; shift 2;;
		--local) LOCAL_MODE=true; shift;;
		--conf) CONF_PATH="$2"; shift 2;;
		--dry-run) DRY_RUN=true; shift;;
		--no-restart) NO_RESTART=true; shift;;
		--output) OUT_PATH="$2"; shift 2;;
		--input) IN_PATH="$2"; shift 2;;
		--site-name) SITE_NAME="$2"; shift 2;;
		--domain) DOMAIN="$2"; shift 2;;
		--project) PROJECTS+=("$2"); shift 2;;
		--city) CITY="$2"; shift 2;;
		--region) REGION="$2"; shift 2;;
		--country) COUNTRY="$2"; shift 2;;
		--zip) ZIP="$2"; shift 2;;
		--latitude) LATITUDE="$2"; shift 2;;
		--longitude) LONGITUDE="$2"; shift 2;;
		--ls-instance) LS_INSTANCE="$2"; shift 2;;
		--ls-lease-duration) LS_LEASE_DURATION="$2"; shift 2;;
		--check-interval) CHECK_INTERVAL="$2"; shift 2;;
		--allow-internal) ALLOW_INTERNAL="$2"; shift 2;;
		--admin-name) ADMIN_NAME="$2"; shift 2;;
		--admin-email) ADMIN_EMAIL="$2"; shift 2;;
		--nic-conf) NIC_CONF="$2"; shift 2;;
		*) echo "Unknown option: $1" >&2; usage; exit 1;;
	esac
done

# Basic validation
if [[ ( -n "$ADMIN_NAME" && -z "$ADMIN_EMAIL" ) || ( -n "$ADMIN_EMAIL" && -z "$ADMIN_NAME" ) ]]; then
	echo "--admin-name and --admin-email must be set together" >&2
	exit 1
fi

case "$CMD" in
	save)
		do_save
		;;
	restore)
		do_restore
		;;
	update)
		do_update
		;;
	create)
		do_create
		;;
	extract)
		do_extract
		;;
	multi-nic)
		do_multinic
		;;
	*) echo "Unknown command: $CMD" >&2; usage; exit 1;;
esac

exit 0
