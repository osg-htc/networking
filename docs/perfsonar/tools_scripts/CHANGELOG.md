<!-- markdownlint-disable MD024 -->
<!-- Keep-a-changelog style: each release repeats the same section headings. -->

## [Unreleased] - 2027-01-01 (fasterdata-tuning: fq layout and drops)

- fasterdata-tuning.sh 1.3.18: apply warns if `fq` cannot be set on each queue
  and the NIC keeps a single `fq` (found by NET2). Before, it reported success,
  so a test could run with another layout than intended. It also warns if `fq`
  cannot be set at all.
- fasterdata-tuning.sh 1.3.18: the audit reports a single `fq` on a multi-queue
  NIC. Hosts tuned with a version before 1.3.17 have this until the next apply.
- fasterdata-tuning.sh 1.3.18: the audit reports qdisc drops above 0.001% of the
  packets, and how many exceeded the per-flow limit of `fq`. New fields per
  interface in `--json`: `qdisc_sent_packets`, `qdisc_drops` and
  `fq_flow_limit_drops`.
- packet-pacing.md: how to recognise `fq` drops and test a higher `flow_limit`.

## [Unreleased] - 2026-12-31 (fasterdata-tuning: complete and checked restore)

- fasterdata-tuning.sh 1.3.17: `--restore-state` compares the host with the
  saved state at the end, lists every setting that still differs, and exits
  with status 2 if there are any. Before, it always reported success. Scripts
  that check the exit status can now stop on an incomplete restore.
- fasterdata-tuning.sh 1.3.17: save and restore cover more (found by NET2):
  - Options of `fq` and `fq_codel`, also per queue. Before, a recreated qdisc
    could get another quantum, which the kernel takes from the MTU.
  - Each offload. Before, restoring `tcp-segmentation-offload` also switched on
    members that were off, such as `tx-tcp-mangleid-segmentation`.
  - `tcp_allowed_congestion_control`: `bbr` stayed allowed after a restore.
  - The tuned profile is now restored first, because it changes sysctls.
- State files from earlier versions still work, but do not have the new
  settings. Save a new state after upgrading.
- fasterdata-tuning.sh 1.3.17: `--diff-state` compares everything that is
  saved, not only sysctls, MTU and `txqueuelen`.
- fasterdata-tuning.sh 1.3.17: **changed behaviour**: apply sets `fq` on each
  queue of a multi-queue NIC (`mq` with `fq`). Before, it replaced the queues
  with a single `fq`, whose lock and packet limit all queues share.
- fasterdata-tuning.sh 1.3.17: the audit no longer reports SMT as on when no
  core runs two threads. New field `smt_active` in `--json`.

## [Unreleased] - 2026-12-23 (fasterdata-tuning: tbf rate cap)

- fasterdata-tuning.sh 1.3.16: the `tbf` cap was 8 times too high, because `tc`
  reads `mbps` as megabytes per second. The default cap on a 25G port was
  180 Gbit/s; it is now 22.5 Gbit/s. `2000mbps` and `2gbps` now mean bits per
  second, as documented; `mbit` and `gbit` work as before.
- **Check before upgrading:** an explicit rate now really caps the whole
  interface. The packet pacing guide suggested 2 Gbps for a 10G host, meant per
  stream; use `--apply-packet-pacing` without a rate for that.
- Hosts that already have a cap keep the old one until apply is run again.
- fasterdata-tuning.sh 1.3.16: no default cap when the link speed is unknown
  (before, a fixed rate); an invalid rate stops before anything is changed; the
  burst is at least one 9000-byte frame; `--dry-run` shows the cap.

## [Unreleased] - 2026-12-23 (fasterdata-tuning: apply one group of settings)

- fasterdata-tuning.sh 1.3.15: new option `--group` for `--mode apply` changes
  only the named groups: `buffers`, `queues`, `nic`, `pacing`, `cc`, `host` and
  `boot`. Everything else keeps its value, also in `90-fasterdata.conf` and
  `ethtool-persist.service`. Without `--group`, apply does the same as before.
- fasterdata-tuning.sh 1.3.15: `--apply-tcp-cc` is now also written to
  `90-fasterdata.conf`. Before, the file always said `bbr`, so the choice was
  lost at the next boot.
- fasterdata-tuning.sh 1.3.15: `--dry-run` lists each sysctl and interface
  setting that apply would change.

## [Unreleased] - 2026-12-23 (fasterdata-tuning: ring buffer audit and --apply-rings)

- fasterdata-tuning.sh 1.3.14: the audit reports ring buffers below the NIC's
  maximum, for example `rings 511/511 (max 2047/2047)`. Before, it looked for
  text that `ethtool -g` does not print, so small rings were never reported
  (and `--json` always listed them, with an empty maximum: `max /`). Expect
  more hosts to show interfaces needing attention.
- fasterdata-tuning.sh 1.3.14: new option `--apply-rings` raises the rings to
  the maximum in apply mode and at boot (`ethtool-persist.service`). Without
  it, apply leaves the rings alone, as it did in practice before.

## [Unreleased] - 2026-12-23 (fasterdata-tuning: restore SMT and ring buffers)

- fasterdata-tuning.sh 1.3.13: `--restore-state` restores the runtime SMT state
  and the ring buffer sizes. The guide already said so, but they were only
  saved. Ring sizes are set only where they differ.
- fasterdata-tuning.sh 1.3.13: `--save-state` records the current ring sizes.
  Before, it always saved 0, so state files from earlier versions leave the
  rings as they are.
- fasterdata-tuning.sh 1.3.13: on hosts with CPU frequency scaling,
  `--restore-state` stopped after the first CPU's governor and never restored
  the tuned profile.

## [Unreleased] - 2026-12-23 (fasterdata-tuning: restore, offline and JSON fixes)

- fasterdata-tuning.sh 1.3.12: `--restore-state` puts back the saved qdisc.
  Before, it misread the saved value and set every NIC to `pfifo_fast`. State
  files from earlier versions restore correctly too. A qdisc the script cannot
  rebuild is removed, so the kernel default returns, with a warning.
- fasterdata-tuning.sh 1.3.12: the script no longer stops without a message
  when `dnf` lists no kernels (no network and no cached metadata).
- fasterdata-tuning.sh 1.3.12: `--json` with several `--ifaces` lists each
  interface; before, they were merged into one entry.
- fasterdata-tuning.sh 1.3.12: `--mode apply --dry-run` no longer changes the
  tuned profile.

## [Unreleased] - 2026-12-23 (fasterdata-tuning: bonded and Ubuntu hosts)

- fasterdata-tuning.sh 1.3.11: audit fixes found on NET2's bonded dCache pools
  (AlmaLinux 9 and Ubuntu 24.04):
  - IPv6 is looked for on every interface, not only the tuned NICs, and the
    interfaces are named. Before, an address on a bond or VLAN was missed.
  - The state of a bond member is its link state (`UP`), not the bond's name;
    the bond is shown as `master=bond0`.
  - Driver info fits on one line; `version` no longer picks up
    `firmware-version` and `expansion-rom-version`.
  - The driver's package is also found with `dpkg`, and install hints name the
    `apt` packages on Debian and Ubuntu.
  - bbr that is only an unloaded module is reported as such. `--mode apply`
    loads `tcp_bbr` and writes `/etc/modules-load.d/bbr.conf`; save/restore
    covers both.
  - No `smt/control` command is suggested when SMT cannot be switched at
    runtime (disabled in firmware, or `nosmt=force`).
  - A multi-queue NIC is shown as `mq(fq)` or `mq(fq_codel)`, and `mq` with
    only `fq` children counts as paced. `fq_codel` no longer counts as `fq`.
    For a bond or VLAN, pacing is checked on the NICs below it.
  - On a host that uses bbr without `fq`, the audit says "BBR paces itself; fq
    recommended" instead of "needs packet pacing".
- fasterdata-tuning.sh 1.3.11: **changed behaviour**: `rmem_max`, `wmem_max`
  and the maxima of `tcp_rmem`/`tcp_wmem` above the recommendation are no
  longer mismatches (shown as `>= rec`), and `--mode apply` keeps them. The new
  option `--lower-buffers` restores the old behaviour.

## [Unreleased] - 2026-12-12 (lsregistration multi-nic: IPv6 host_name)

- perfSONAR-update-lsregistration.sh 1.2.1: `multi-nic` writes a NIC's public
  IPv6 address as a `host_name` of its `<host>`, next to the IPv4 address and
  DNS name. Before, IPv6 was only listed in the `<service>` blocks, so the
  Lookup Service host record (`host-name`) had IPv4 only and pwa-next showed
  dual-stack testpoints as IPv4-only (found on argus-l2/argus-t2 at NET2).
  Private IPv6 addresses (ULA, link-local, loopback) are left out of the host
  and its services unless `--allow-internal 1`.

## [Unreleased] - 2026-11-29 (multi-NIC: config generation keeps private NICs)

- perfSONAR-pbr-nm.sh 1.2.1: `--generate-config-auto` skipped a private NIC
  set up by this script, because its gateway is only in the NIC's own table
  (`0.0.0.0/0 <gw> table=30x`, `ipv4.never-default yes`), not in
  `ipv4.gateway` or the main table. On psumvm01-03.aglt2.org the generated
  config listed only the public NIC. A default route in the connection's static
  routes or in any kernel table now counts as the NIC's gateway, as does the
  next hop of the NIC's extra route when it is on the NIC's subnet.
- perfSONAR-pbr-nm.sh 1.2.1: `--generate-config-auto` writes the connection's
  extra IPv4 route as `NIC_IPV4_ADDROUTE` (before: always `"-"`, so re-running
  the script on a generated config removed the route). One route per NIC;
  further routes and routes without a next hop are logged as warnings.

## [Unreleased] - 2026-11-29 (multi-NIC: extra routes in the main table)

- perfSONAR-pbr-nm.sh 1.2.0: `NIC_IPV4_ADDROUTE` routes also go into the main
  table, not only into the NIC's own table (and for the `DEFAULT_ROUTE_NIC`
  they were not installed at all). Traffic that is not bound to a source
  address, such as pScheduler asking the other participant's server for its
  tools, followed the default route out of the public NIC. Found on
  psumvm01/02.aglt2.org: private-network throughput tests to MSU failed with
  "Error getting tools from 10.10.128.31: Connection timed out", while rtt and
  latency tests, which bind the source address, worked. In-place mode clears a
  connection's routes first, so each re-run also removed a main-table route
  added by hand.
- perfSONAR-pbr-nm.sh 1.2.0: an entry given as a prefix only (`"10.10.0.0/22"`,
  as in the install guides' example) goes via the NIC's IPv4 gateway; before,
  it was installed as an on-link route. Format: `"<prefix> [<next-hop>]
  [nmcli route attributes]"`.

## [Unreleased] - 2026-11-28 (host metrics through node_exporter)

- node_exporter.defaults: the systemd collector's unit filter matches the
  container's unit names (`apache2`, `owamp-server`, `twamp-server`,
  `postgresql@<ver>-main`, `osg-*`); before, Apache, TWAMP and PostgreSQL were
  invisible to central monitoring. Enables the textfile collector
  (`/var/lib/prometheus/node-exporter`).
- install-systemd-units.sh 1.10.0: mounts `/opt/perfsonar-tp/state/node-exporter`
  there and installs `perfSONAR-host-metrics.sh` with
  `perfsonar-host-metrics.timer` (every minute; `--no-host-metrics` to skip).
- perfSONAR-host-metrics.sh 1.0.0 (new): writes `host.prom`: container state
  and image digest, chrony/PTP sync, host units, flowd-go experiment, Let's
  Encrypt certificate expiry, helper script versions.
  1.0.1: `perfsonar_tp_container_image_info{digest}` is the registry index
  digest (what the registry and `promote-tag.yml` show); the platform manifest
  digest moved to `manifest_digest`. 1.0.0 reported either, depending on
  podman's RepoDigests order.
- perfSONAR-auto-update.sh 1.2.0: writes `autoupdate.prom`; failed pulls are
  counted and make the run unsuccessful.
- perfSONAR-health-monitor.sh 1.2.0: writes `health.prom`, including the
  rate-limited ALERT that before only reached the host log file.
- update-perfsonar-deployment.sh 1.20.0: a unit without the textfile mount is
  stale (`--apply` regenerates it and installs the timer); checks the installed
  copies of the health-monitor and host-metrics scripts.
- install_tools_scripts.sh 1.0.9: fetches perfSONAR-host-metrics.sh.

Works with current production images (node_exporter reads the directory
whatever the image); OSG images with the `textfile` feature also write
`osg-container.prom` and ship the same node_exporter options themselves.

## [Unreleased] - 2026-11-28 (image fixes reach Let's Encrypt hosts; persistent LS registration)

Needs an OSG testpoint image with the label feature `tls-auto` / `state-dirs`
(osg-htc/perfsonar-testpoint-docker, 5.2.6-osg2 and later). With older images
the previous behaviour is kept.

- install-systemd-units.sh 1.9.0: Option B mounts only `/etc/letsencrypt`
  (read-only); no `/var/www/html` (it hid image files such as
  `host_exporter.wsgi`) and no host `default-ssl.conf` (seeded once, so image
  fixes never reached it); no entrypoint wrapper. LS settings, LS client
  UUID/keys and pSConfig agent state persist under `/opt/perfsonar-tp/conf` and
  `/opt/perfsonar-tp/state`, seeded from the running container. Certbot runs
  from `perfsonar-certbot.timer` with a pinned image and no Podman socket; the
  host reloads Apache after a renewal. New `--image`, `--certbot-image`.
- perfSONAR-auto-update.sh 1.1.0: follows the image the container runs (a host
  on another tag was restarted every night); certbot sidecar updates restart
  the certbot unit, not the testpoint.
- update-perfsonar-deployment.sh 1.19.0: reports the old Option B mounts,
  wrapper, unpersisted state and certbot sidecar; `--apply` converts the host,
  keeping its image.
- perfSONAR-update-lsregistration.sh 1.2.0: writes a bind-mounted
  `lsregistrationdaemon.conf` in place on the host.
- perfSONAR-orchestrator.sh 1.4.0: Step 8.1 sets site, administrator and
  communities for the Lookup Service (`--ls-*` options); Option B uses the
  pinned certbot image and the renewal timer.
- seed_testpoint_host_dirs.sh 2.1.0: nothing extra to seed for `--with-le` with
  such images.
- Docs: Option B rewritten; new "Persistent registration state" section;
  certificate troubleshooting for the timer.

## [Unreleased] - 2026-11-20 (Lookup Service registration on multi-NIC hosts)

### Added

- `perfSONAR-update-lsregistration.sh` v1.1.0: new `multi-nic` command (with `--nic-conf FILE`). It reads
  `/etc/perfSONAR-multi-nic-config.conf` and writes one Lookup Service `<host>` per public NIC (host name, its own
  interface, services with explicit addresses), keeping all other settings. Supports `--dry-run`, `--local` and the
  container options like the other commands.

### Fixed

- **Multi-NIC hosts were registered under only one name.** The default `lsregistrationdaemon.conf` autodiscovers one
  primary address, so on psum01.aglt2.org (NICs psum01, psum02, psum02-100g) only one name was in the Lookup
  Service, and which one changed over time. The other names went stale in the OSG/WLCG pSConfig Web Admin. Checked
  by running the daemon with the generated configuration against a capture endpoint: three host records, each with
  its own interface and services, one shared `client-uuid`.

- **`update`, `create` and `restore` aborted after writing the file** (since v1.0.1): they call
  `restart_lsregistration_local`/`restart_lsregistration_container`, which were never defined, so the run ended with
  "command not found" and the daemon was not restarted. Both helpers are now defined (unit
  `perfsonar-lsregistrationdaemon`, then `lsregistrationdaemon`, then SIGHUP), host and container.
- Deployed on psum01.aglt2.org: the production Lookup Service shows three host records (psum01, psum02,
  psum02-100g), each with its own interface and services.

### Known issue

- `lsregistrationdaemon.conf` is not bind-mounted by the testpoint compose files, so changes made with this script
  are lost when the container is re-created. Documented in `multiple-nic-guidance.md`; the bind mount (seeded from
  the running container) is planned.
- `ls_lease_duration` has no effect on new registrations with perfSONAR 5.2.x (it is only sent with bulk renews,
  which the 2026 Lookup Service rejects); see `README-lsregistration.md`.

## [Unreleased] - 2026-11-14 (installers on hosts with a site-managed firewall)

### Added

- `perfSONAR-orchestrator.sh` v1.3.0 and `perfSONAR-toolkit-install.sh` v1.2.0: new `--no-firewall`. The firewall
  step runs `perfSONAR-install-nftables.sh`, whose ruleset starts with `flush ruleset`; on a host whose firewall is
  managed by the site (Ansible, Puppet) that removes the site's rules. With `--no-firewall` the step is skipped
  without a prompt and the ports perfSONAR needs are logged. The toolkit installer still applies the exporter ACLs
  and warns when firewalld is active, because the perfsonar-toolkit RPMs enable it.

### Fixed

Found installing psmsu05.aglt2.org (container) and psumvm03.aglt2.org (toolkit) with the routing and firewall steps
skipped:

- **Auto-update timer was tied to the firewall step** (orchestrator): it was offered as "Step 7.4" inside Step 7, so
  skipping the firewall also skipped it, and `--auto-update` tried to install it before the helper scripts were
  bootstrapped (`install-systemd-units.sh not found`). It is now Step 8.2, after the containers are deployed.
- **Skipping Step 4 broke pSConfig enrollment and flowd-go** (both installers): they read
  `/etc/perfSONAR-multi-nic-config.conf`, which only Step 4 wrote. The file is now generated before those steps when
  it is missing. Generating it changes no routing.
- **Step 4 could hang a scripted run in `vi`** (both installers): the editor now opens only on a terminal and
  without `--yes`.
- **Nine empty dangling volumes after every install** (`seed_testpoint_host_dirs.sh` v2.0.2): the temporary
  containers used to copy files out of the image were removed without `-v`.

## [Unreleased] - 2026-11-13 (served certificate check)

### Added

- `update-perfsonar-deployment.sh` v1.17.0: on Let's Encrypt hosts, compares the certificate Apache serves on port
  443 with the one in `/etc/letsencrypt/live`. Until now only the file was checked, so when certbot renewed the
  certificate but the deploy hook could not reload Apache (podman.socket off, SELinux, an older hook), the updater
  reported the certificate as valid while browsers and monitoring saw the old one expire. The mismatch is reported;
  with `--apply` Apache in the testpoint is reloaded (no restart) and the served certificate is checked again.

## [Unreleased] - 2026-11-11 (Apache log rotation on compose hosts)

### Fixed

- **Apache logs did not rotate on most compose-managed testpoints** (found on psum01.aglt2.org): the `copytruncate`
  fix from `testpoint-entrypoint-wrapper.sh` v1.4.0 only runs when the container starts through the wrapper, and of
  the compose files only `docker-compose.testpoint-le-auto.yml` does that. With the others, a new container's Apache
  wrote to `access.log.1` indefinitely (~100 MB/day).
  - New `perfSONAR-fix-apache-logrotate.sh` v1.0.0 (runs on the host): switches the container's Apache logrotate to
    `copytruncate` and reloads Apache if it is still writing to `access.log.1`. Changes nothing when both are right;
    `--check` only reports.
  - `install-systemd-service.sh` v1.2.0: the compose unit runs it as `ExecStartPost` after every start.
  - `update-perfsonar-deployment.sh` v1.16.0: adds that `ExecStartPost` to an existing compose unit with `--apply`
    (no restart), and a new check fixes a container that is already running, in place.
  - `install_tools_scripts.sh` v1.0.8 fetches the new script.
- The compose files are unchanged. Starting every variant through the wrapper was rejected: with the wrapper as
  entrypoint podman no longer turns on its systemd mode (podman-compose has no setting for it), and
  `testpoint-le` would have become the same as `testpoint-le-auto`.

## [Unreleased] - 2026-11-11 (updater relaunch loop)

### Fixed

- **`update-perfsonar-deployment.sh` relaunched itself forever** (v1.14.0 and v1.15.0, on master for a few hours on
  2026-11-11): the header version was changed but `VERSION` stayed `1.13.1`, so the self-update check after Phase 1
  saw a "new" version on every pass. The script never got past downloading helper scripts and changed nothing on the
  host. Stop a looping run with Ctrl-C and run it again; it fetches v1.15.1 and continues normally.
  - v1.15.1 sets `VERSION` to match and relaunches at most once per run.
  - `perfSONAR-diagnostic-report.sh` reported itself as 1.6.1; `VERSION` is now 1.7.0.
  - CI (`verify-site-scripts.sh`) now fails when a script's header version and `VERSION` variable differ.

## [Unreleased] - 2026-11-11 (compose hosts orphan volumes too; storage check)

### Fixed

- **Compose-managed testpoints orphaned volumes on every restart**: `podman-compose down` removes the containers but
  not the anonymous volumes the testpoint image declares (`/var/log`, `/var/lib/postgresql`), and `down -v` removes
  only named volumes (verified with podman-compose 1.5.0). This is the compose form of the `/var` fill-up fixed for
  direct units in `install-systemd-units.sh` v1.6.2.
  - `install-systemd-service.sh` v1.1.0: `ExecStop` now stops the containers, removes the project's containers with
    `podman rm -f -v`, then runs `down`.
  - `update-perfsonar-deployment.sh` v1.15.0: patches an existing compose-wrapper unit's `ExecStop` the same way with
    `--apply` (no restart needed), and its own compose restarts use the same sequence.
- Quick-deploy "/var filling up" steps: the in-place logrotate fix also needs `systemctl reload apache2` in the
  container. Without it Apache keeps writing to the renamed `access.log.1` and `copytruncate` never takes effect until
  the next container start.
- Corrected the date of the previous entry and of `update-perfsonar-deployment.sh` v1.14.0 (2026-11-11, not 11-12).

### Added

- `perfSONAR-diagnostic-report.sh` v1.7.0: "container storage" known-issue check. Reports volumes attached to no
  container and how much they hold, how full the container storage filesystem is, a unit that still orphans volumes,
  and Apache logs that are not rotating in the container.
- `update-perfsonar-deployment.sh` v1.15.0: reports orphaned volumes and storage usage on every run, with the command
  to remove them (never removes them itself).

## [Unreleased] - 2026-11-11 (one container update mechanism)

### Fixed

- **Containers were never updated on older installs, and `podman-auto-update.service` failed every night** (found on
  psum05.aglt2.org). Two update mechanisms were installed side by side and neither worked:
  - `podman-auto-update.timer`, enabled by older versions of the quick-deploy guide, acts on containers labelled
    `io.containers.autoupdate`, but also needs a `PODMAN_SYSTEMD_UNIT` label that our containers never had, so it
    failed with exit 125.
  - The compose-era `/usr/local/bin/perfsonar-auto-update.sh` waited for "Downloaded newer image", which podman never
    prints, so it pulled images but never restarted anything. The current `perfSONAR-auto-update.sh` was never copied
    over it.
- `install-systemd-units.sh` v1.7.0: drops the `io.containers.autoupdate` label from the units; with `--auto-update`
  disables `podman-auto-update.timer` unless another container uses it; keeps an installed
  `/usr/local/bin/perfsonar-auto-update.sh` current on every run.
- `update-perfsonar-deployment.sh` v1.14.0: new auto-update check reports (and with `--apply` fixes) a stale
  `/usr/local/bin/perfsonar-auto-update.sh` and an enabled `podman-auto-update.timer`. Direct units still using
  `podman rm -f` without `-v` (the `/var` fill-up fixed in v1.6.2) or carrying the `io.containers.autoupdate` label
  are regenerated, so existing hosts pick up both fixes with `--apply`.
- The compose files keep their `io.containers.autoupdate` labels: changing them would recreate every compose site's
  containers for no functional gain.

## [Unreleased] - 2026-11-11 (orphaned podman volumes and unrotated Apache logs fill /var)

### Fixed

- **`/var` filled up, stopping PostgreSQL and pScheduler** (psum05.aglt2.org: 310 orphaned podman volumes, 44.5 GB;
  pScheduler returned HTTP 500 for `/tests` and `/archivers`). There were two causes:
  - `install-systemd-units.sh` v1.6.2: the units ran `podman rm -f` without `-v`, so every restart or auto-update left
    the container's anonymous volumes (`/var/log`, `/var/lib/postgresql`, certbot's `/var/lib/letsencrypt`) behind.
    All `podman rm` calls now use `-v`, including the temporary seed container.
  - `testpoint-entrypoint-wrapper.sh` v1.4.0: the image's `/usr/sbin/policy-rc.d` (exit 101) silently refuses the
    `invoke-rc.d apache2 reload` in logrotate's postrotate, so Apache wrote to `access.log.1` indefinitely
    (~100 MB/day; one 15 GB file seen). On every start the wrapper now switches `/etc/logrotate.d/apache2` to
    `copytruncate`. It does nothing if that is already done and never stops the container from starting.
  - Existing hosts need a one-time cleanup and to reinstall the units: see "/var filling up" in the quick-deploy
    troubleshooting guide.
- Corrected author name typo ("Shank" → "Shawn") and removed duplicated header lines in
  `testpoint-entrypoint-wrapper.sh` and `perfSONAR-install-nftables.sh`; `perfSONAR-install-nftables.sh.sha256` no
  longer contains an absolute local path.

## [Unreleased] - 2026-10-22 (flowd-go firefly forwarding, no TCP enrichment)

### Fixed

- **flowd-go logged a netlink warning every minute**: with the 1.4.0/1.5.0 configuration (TCP enrichment on), flowd-go
  2.5.0 on EL9 logs `error getting TCP information ... net type 19 not implemented` every 60 seconds (seen on
  psum01.aglt2.org).
  - `perfSONAR-install-flowd-go.sh` v1.6.0 turns enrichment off and forwards fireflies through a local firefly
    listener (`127.0.0.1:10514`) plus the firefly backend, keeping perfsonar-plugin packet marking. New
    `--firefly-bind-port` and `--no-firefly-receiver` options. First proposed as PR #84, rebuilt on top of v1.5.0.
  - Existing hosts keep their old `/etc/flowd-go/conf.yaml` until the installer is rerun with `--yes`.

## [Unreleased] - 2026-10-20 (lsregistration helper must run as root)

### Fixed

- **"Container 'perfsonar-testpoint' not found" while the testpoint was running**: run as a normal user,
  `perfSONAR-update-lsregistration.sh` looked at that user's podman containers, never root's (reported by UTA).
  v1.0.4 stops with "Run this as root" in container modes, and prefers `podman` over the `podman-docker` wrapper.

## [Unreleased] - 2026-10-19 (flowd-go from the SciTags repository)

### Fixed

- **flowd-go install failed with HTTP 404**: `perfSONAR-install-flowd-go.sh` installed a fixed RPM URL
  (`flowd-go-2.5.0-1`) that has been removed from CERN's SciTags repository (reported by UTA on test01.swt2.uta.edu).
  - `perfSONAR-install-flowd-go.sh` v1.5.0 writes `/etc/yum.repos.d/scitags.repo` and installs the newest flowd-go
    from it, so `dnf update` keeps it current. It uses the repository for the running EL version, falling back to the
    EL9 one. `--repo-url` and `--rpm-url` override the default; `--uninstall` removes the repo file.
  - `perfSONAR-update-lsregistration.sh` v1.0.3: when the testpoint container does not exist, it says how to check
    `perfsonar-testpoint.service` instead of only "Container ... not found".

## [Unreleased] - 2026-10-13 (orchestrator enables EPEL)

### Fixed

- **Orchestrator package step on fresh hosts**: `podman-compose` and `fail2ban` come only from EPEL, which the
  orchestrator never enabled, so on a fresh EL9/EL10 host `dnf install` failed with "No match for argument" and the
  orchestrator stopped (reported by UTA on a rebuilt test01.swt2.uta.edu).
  - `perfSONAR-orchestrator.sh` v1.2.0 enables EPEL after CRB (`epel-release` on AlmaLinux/Rocky, the Fedora
    `epel-release-latest-<major>` RPM on RHEL). `--no-epel` skips it.
  - If the install still fails, it retries without the EPEL-only packages and lists what is missing instead of
    aborting. `--help` prints the whole usage block.
  - The install guide's manual package step shows how to enable CRB and EPEL first.

## [Unreleased] - 2026-10-13 (process limit for systemd units)

### Fixed

- **Testpoint process limit**: the systemd unit written by `install-systemd-units.sh` had no `--pids-limit`, so
  podman's default of 2048 processes applied, while the compose files set `pids_limit: 8192`. psmsu01.aglt2.org
  reached the limit after it was enrolled (pScheduler: "can't start new thread").
  - `install-systemd-units.sh` v1.6.1 adds `--pids-limit=8192`.
  - `update-perfsonar-deployment.sh` v1.13.1 refreshes direct units without it (`--apply --restart`).
  - `perfSONAR-diagnostic-report.sh` v1.6.1 flags units without `--shm-size` or `--pids-limit`.

## [Unreleased] - 2026-10-12 (pSConfig enrollment check)

### Fixed

- **Hosts with no pSConfig remote went unnoticed** (found on psmsu01/psmsu02.aglt2.org, which had `"remotes": []`
  since their install in February: they took part in tests other hosts scheduled but created none of their own,
  while pScheduler and the health check looked fine).
  - `update-perfsonar-deployment.sh` v1.13.0 checks `psconfig remote list` (container and toolkit) and, with
    `--apply`, enrolls the host with `perfSONAR-auto-enroll-psconfig.sh`.
  - `perfSONAR-diagnostic-report.sh` v1.6.0 reports it as a known issue and lists the remotes.
  - `perfSONAR-orchestrator.sh` v1.1.9 checks the result of Step 9 and says so loudly if no remote was added
    (failures were ignored before).
  - `perfSONAR-auto-enroll-psconfig.sh` v1.1.0 restarts `psconfig-pscheduler-agent` after enrolling.
  - Install guide: warning on checking enrollment.

## [Unreleased] - 2026-10-12 (multi-NIC ARP settings)

### Fixed

- **ARP flux on hosts with several NICs** (found on psum01.aglt2.org: three NICs in one /23). With the kernel defaults
  (`arp_ignore=0`, `arp_announce=0`) every NIC answered ARP for every local address; a 25G NIC also answered for the
  100G test address, so its traffic could arrive on the wrong card, and strict `rp_filter=1` could drop packets that
  source-based routing expects.
  - `perfSONAR-pbr-nm.sh` v1.1.0 writes `/etc/sysctl.d/90-perfsonar-multinic.conf` (`arp_ignore=1`,
    `arp_announce=2`, `rp_filter=2`) when it configures two or more IPv4 NICs, applies it and sends gratuitous ARPs.
    New options `--no-multinic-sysctl` and `--multinic-sysctl-only`.
  - `update-perfsonar-deployment.sh` v1.12.0 checks multi-NIC hosts (container and toolkit) and applies the same
    settings with `--apply`; no restart needed.
  - `perfSONAR-diagnostic-report.sh` v1.5.0 reports the issue and collects `rp_filter`.
  - Install guide: "Several NICs on one host" section with a check.

## [Unreleased] - 2026-10-09 (Let's Encrypt renewal fixes)

### Fixed

Found while updating psmsu01.aglt2.org (certificate expired since 28 July) and psum05.aglt2.org:

- **Let's Encrypt mode not detected** (`install-systemd-units.sh` v1.6.0): only an existing `perfsonar-certbot.service`
  counted, so the updater regenerated psmsu01's unit as testpoint-only and Apache fell back to a self-signed
  certificate. LE mode is now also detected from the existing unit's `/etc/letsencrypt` mount, or from a certbot
  service in `docker-compose.yml` plus a certificate in `/etc/letsencrypt/live`.
- **Renewed certificates never loaded** (`install-systemd-units.sh` v1.6.0): the certbot unit lacked
  `--security-opt label=disable` (the compose files have `security_opt: label=disable`), so SELinux denied executing
  the deploy hook (exit 126) and connecting to the Podman socket. The unit also dropped `--systemd=always` (certbot
  does not run systemd) and uses `Wants=` instead of `Requires=` on the testpoint, so a testpoint restart no longer
  stops certbot.
- **podman.socket never enabled**: the deploy hook needs `/run/podman/podman.sock`. `install-systemd-units.sh` enables
  it in LE mode, and the updater enables it with `--apply`.
- **Deploy hook restarted the container** (`certbot-deploy-hook.sh` v2.1.0): it now reloads Apache inside the testpoint
  (`systemctl reload apache2`, then `apachectl graceful`) through the Podman API and restarts the container only if
  that fails. A restart through the API made the systemd unit's `podman run` exit, so systemd removed the container
  and started a new one after 10 s.
- **Unmanaged certbot container from the orchestrator** (`perfSONAR-orchestrator.sh` v1.1.8): Option B started certbot
  with a separate `podman run -d`, outside systemd; it now restarts `perfsonar-certbot.service`.
- **Updater Let's Encrypt checks** (`update-perfsonar-deployment.sh` v1.11.0): repairs a missing or outdated certbot
  unit and enables `podman.socket` with `--apply`; warns when certbot is not running and when a certificate is expired
  or expires within 14 days. In report-only mode Phase 4 no longer says "restart not needed" when changes were
  reported.
- Install guide: deploy-hook requirements, a troubleshooting entry for an expired certificate with certbot not
  running, and updated steps for "Certificate not loaded after renewal".

## [Unreleased] - 2026-10-09 (updater report-mode messages)

### Fixed

- **Misleading report-only message** (`update-perfsonar-deployment.sh` v1.10.1, seen on psum05.aglt2.org): without
  `--apply`, Phase 4 said "Changes were applied but container was NOT restarted" although nothing was applied. It now
  says nothing was applied and a restart will be needed (same for toolkit hosts).
- **Phase 1 in report-only mode**: the updater, its `--help` and the install guide now say that helper scripts in
  `tools_scripts/` are refreshed in every mode; `--apply` governs config, compose, unit and resolver changes.
- **`perfSONAR-configure-exporter-acls.sh` v0.1.1**: added the standard header with a `# Version:` line; the updater
  listed it as "v?".
- **CHANGELOG.md lint**: disabled MD024 (repeated "Fixed"/"Changed" headings are the changelog's format) and fixed
  the other markdownlint errors, so PRs that touch this file pass the Code Quality check.

## [Unreleased] - 2026-10-09 (shm_size, restart verification)

### Fixed

- **PostgreSQL shared memory**: the testpoint now runs with 512 MB of shared memory (`shm_size: 512m` in the four
  compose files, `--shm-size=512m` in the unit from `install-systemd-units.sh` v1.5.2); PostgreSQL inside the
  container (pScheduler) runs out with the 64 MB default.
- **Restart reported as success when it failed** (`update-perfsonar-deployment.sh` v1.10.0): after restarting through
  systemd the unit must be active and the container must have a new start time. On psum01.aglt2.org the unit failed
  but the old container was still running, and the updater said "Container is running".
- **Compose-wrapper unit that cannot start**: its `ExecStart` is checked against `podman-compose up --help`; options
  podman-compose 1.5.0 rejects (here `--shm-size=512m`, which would have kept psum01's testpoint down after a reboot)
  are reported, `--shm-size` is moved into `docker-compose.yml` with `--apply`, and the restart is skipped if other
  rejected options remain. A compose-wrapper unit that is not active is brought `down` before it is started, so the
  containers are actually recreated.
- **Compose refresh**: keeps the host's `shm_size`, marks volume lines kept from the previous file, and treats
  comment-only differences as no change (no restart). Direct units without `--shm-size` are refreshed.

## [Unreleased] - 2026-10-09 (compose-managed hosts)

### Fixed

- **Compose-managed hosts** (found testing on psum01.aglt2.org): hosts whose `perfsonar-testpoint.service` runs
  `podman-compose up` (older `install-systemd-service.sh`) were treated like direct `podman run` units.
  `update-perfsonar-deployment.sh --apply` would have regenerated the unit with `install-systemd-units.sh --force`,
  switching the host to a direct unit without its compose-defined certbot service.
  - `update-perfsonar-deployment.sh` v1.9.0 detects the unit kind; compose-wrapper units are left alone (their mounts
    and health check come from `docker-compose.yml`) and restarted through systemd.
  - `install-systemd-units.sh` v1.5.1 refuses to replace a compose-wrapper unit unless `--convert-from-compose` is
    given, and then enables Let's Encrypt mode if the compose file has a certbot service.
  - `perfSONAR-diagnostic-report.sh` v1.4.0 checks compose-managed hosts in `docker-compose.yml`.
- **Compose refresh dropped local settings** (`update-perfsonar-deployment.sh` v1.9.0): volume lines active in the
  current `docker-compose.yml` but commented out in the template (e.g. the `node_exporter.defaults` cpufreq
  workaround) are kept. The file is not replaced if the new version would bind-mount a host path that does not exist,
  and the switch from a whole `/etc/apache2` mount to the single `default-ssl.conf` is explained.
- `check-perfsonar-dns.sh` v1.2.1: no missing-AAAA warning for internal names (e.g. `psum01.local` on 10.x); the list
  of checked names is printed on one line.
- `perfSONAR-pbr-nm.sh` v1.0.3: `--dry-run` no longer asks for confirmation.

## [Unreleased] - 2026-10-09 (health check and D-Bus)

### Fixed

- **No container health check on systemd-managed testpoints** (`install-systemd-units.sh` v1.5.0): the unit now runs
  podman with `--health-cmd "pscheduler troubleshoot --quick"` (60s interval, 30s timeout, 3 retries, 120s start
  period, the same as the compose files). Previously `perfSONAR-health-monitor.sh` only ever logged "no healthcheck
  defined" on these hosts and never restarted a broken container.
- **Container `dbus.socket` failed** (`install-systemd-units.sh` v1.5.0, compose files): the host's `/run/dbus` is no
  longer bind-mounted read-only over the container's. The perfSONAR services that node_exporter's systemd collector
  watches run inside the container, so the collector needs the container's own D-Bus; the `container_use_dbusd`
  SELinux boolean is no longer needed.
- **Restart loops** (`perfSONAR-health-monitor.sh` v1.1.0): at most 3 restarts per hour (`MAX_RESTARTS`,
  `RESTART_WINDOW`), then an ALERT with what to check (DNS, time sync) instead of restarting again; the output of the
  failed health check is logged. `install-systemd-units.sh` refreshes an installed monitor on every run.

### Changed

- `update-perfsonar-deployment.sh` v1.8.0: a unit with the host `/run/dbus` mount or without `--health-cmd` is treated
  as stale and regenerated with `--apply`; the `/run/dbus` mount is no longer required or patched in.
- `perfSONAR-diagnostic-report.sh` v1.3.0: service-unit check updated accordingly; the SELinux D-Bus boolean is only
  reported where the old mount is still present.
- `seed_testpoint_host_dirs.sh` v2.0.1, `node_exporter.defaults`, testpoint guide: notes updated.

## [Unreleased] - 2026-10-08 (perfSONAR-pbr-nm.sh)

### Fixed

- **DNS lost after static conversion** (`perfSONAR-pbr-nm.sh` v1.0.2): the script switched connections to
  `ipv4.method manual` with address and gateway but never set `ipv4.dns`. On hosts whose DNS came from DHCP, the
  servers disappeared the next time the connection was activated or at reboot, leaving `/etc/resolv.conf` with no
  `nameserver` lines (seen on test01.swt2.uta.edu: DNS and chrony both failed). The DNS servers and search domains in
  use at start-up (per device, then `/etc/resolv.conf`) are now written into every profile that has none; an optional
  `DNS_SERVERS=(...)` in the config overrides the fallback for the default-route NIC and is written by the
  generator. The script warns if no configured connection ends up with DNS servers.
- `perfSONAR-pbr-nm.sh` v1.0.1: the "WARNING: This script will REMOVE ALL existing NetworkManager connections" banner
  was printed in the default in-place mode, which keeps existing connections. It is now shown only with
  `--rebuild-all`; in-place mode prints an accurate note instead.
- `perfSONAR-pbr-nm.sh` v1.0.1: colour codes were written literally (`\033[0;31m...`) to the terminal and log. Colours
  now use real escape characters, only when stdout is a terminal and `NO_COLOR` is unset, and the log file never
  contains escape codes. The literal `\n` in "Configuring NIC" lines is replaced by a blank log line.

## [Unreleased] - 2026-10-08

### Fixed

- **Parallel A/AAAA DNS query stall** (`check-perfsonar-dns.sh` v1.1.0): new `--check-resolver` and `--fix-resolver`
  modes. On some hosts (seen on AlmaLinux 10 behind our nftables ruleset) one of the two parallel DNS replies is
  dropped, so every dual-stack lookup waits for the 5 s resolver timeout and `pscheduler troubleshoot` reports the
  host as "Not resolvable or timed out". The check times a dual-stack `getaddrinfo()` with and without
  `single-request-reopen`; the fix sets that option persistently on the active NetworkManager connections
  (`nmcli device reapply`, falling back to `connection up`), verifies it, and restarts a running testpoint.
  Before re-applying, it saves the DNS servers in use into any profile that has none (re-applying a static profile
  without DNS would remove DHCP-learned servers), and skips a connection when neither has DNS.
- `perfSONAR-orchestrator.sh` v1.1.7: new step 7.5 runs `--fix-resolver` after the nftables/SELinux step.
- `update-perfsonar-deployment.sh` v1.7.0: checks for the stall; `--apply` fixes it and `--restart` restarts the
  testpoint container.
- `perfSONAR-diagnostic-report.sh` v1.2.0: known-issue check for the stall.
- **Published DNS records vs. configured addresses** (`check-perfsonar-dns.sh` v1.2.0): the default mode now also
  checks every A/AAAA record published for the host's names (PTR names of configured addresses and `hostname -f`).
  A record pointing to an address no local interface has is an error (e.g. an AAAA record while IPv6 was never
  configured, as found on test01.swt2.uta.edu); a host with global IPv6 but no AAAA record gets a warning. The
  diagnostic report and orchestrator step 6 pick this up automatically.

## [Unreleased] - 2026-09-29

### Fixed

- **Fresh-host container start failure (EL9/EL10)** (`install-systemd-units.sh` v1.4.0): the generated
  `perfsonar-testpoint.service` bind-mounted `/var/www/html`, the whole `/etc/apache2` and `/etc/letsencrypt`
  for every deployment, but `seed_testpoint_host_dirs.sh` v2 (Option A) no longer creates them. On a fresh
  host podman exited 125 (`Error: statfs /var/www/html: no such file or directory`), systemd restart-looped,
  and the orchestrator's pSConfig enrollment failed with `no such container`. Mounts now match the compose
  files: Option A mounts psconfig/tools_scripts/cgroup/dbus/node_exporter only; Option B (`--with-certbot`)
  adds `/var/www/html`, `/etc/letsencrypt` and only `/etc/apache2/sites-available/default-ssl.conf`. The
  installer pre-creates/seeds every host path and refuses to write a unit whose mount sources are missing.
  New `--force` and `--no-certbot` options; LE mode is preserved automatically on re-runs.
- **LE SSL patch killed the container with a single-file mount** (`testpoint-entrypoint-wrapper.sh` v1.3.0):
  `sed -i`/`mv` cannot replace a bind-mounted file ("Device or resource busy"), which under `set -e` exited
  the wrapper. The file is now rewritten in place.
- **SELinux MCS lockout**: certbot unit and orchestrator certbot runs use `:z` instead of `:Z` on
  `/etc/letsencrypt` and `/var/www/html`; the installer resets stale private MCS labels.
- **EL10**: orchestrator enables CodeReady Builder for the running RHEL major version (was hard-coded to 9).

### Changed

- `perfSONAR-orchestrator.sh` v1.1.6: waits for the testpoint container to be running and prints the service
  journal on failure; skips enrollment with a clear message if the container does not exist.
- `update-perfsonar-deployment.sh` v1.5.0: detects stale unit mounts and regenerates the unit with `--apply`.
- `update-perfsonar-deployment.sh` v1.6.0: on hosts managed by systemd (`perfsonar-testpoint.service` present),
  `--restart` always restarts through systemd instead of `podman-compose down/up`, which started the testpoint
  without `--systemd=always`/`--cgroupns host` and competed with the unit for the container. It waits for the
  container to be running and shows the journal on failure; restart hints print the systemd commands.
- `perfSONAR-diagnostic-report.sh` v1.1.0: new known-issue check for missing bind-mount sources.

## [1.3.2] - 2025-12-16

### Fixed

- **Critical JSON state save corruption fix**: Fixed invalid JSON generation in `--save-state` that caused `--restore-state` to fail
- **Fix (1.3.6)**: Respect `--dry-run` in packet pacing application and ensure audit logic checks actual qdisc state; prevent `--mode apply --dry-run` from changing system qdisc or sysctl state.
  - Properly quote non-numeric ring buffer values (e.g., `Mini:`, `push`, `n/a`)
  - Properly quote non-numeric `nm_mtu` values (e.g., `auto`)
  - Sanitize ring buffer values to ensure numeric-only or properly quoted strings
  - Strip embedded newlines from qdisc strings that corrupted JSON structure
- **Fixed packet pacing audit detection**: `--mode audit` now correctly detects if packet pacing is already applied by checking actual qdisc state instead of relying on command-line flags
- Added `repair-state-json.sh` utility script to repair existing corrupted JSON state files

### Changed

- Enhanced JSON generation in `capture_interface_state()` with proper type validation
- Ring buffer values now validated as numeric before embedding in JSON
- Non-numeric values are quoted as strings
- Summary now checks system state for packet pacing instead of flag state

### Notes

- Users with existing corrupted state files can repair them using `repair-state-json.sh <file.json>`
- The script creates backups before repair and validates output with `jq` or Python

## [Unreleased] - 2026-03-20

### Fixed

- **Apache configuration initialization** (testpoint-entrypoint-wrapper.sh v1.2.0): Fixed container startup failure
  when using bind-mounted `/etc/apache2` with Let's Encrypt certificates. The wrapper script now initializes missing
  Apache configuration files on container startup, ensuring Apache can start properly. Includes automatic directory
  structure creation, module enablement, and configuration validation. Resolves issue where fresh deployments would
  fail with "Could not open configuration file /etc/apache2/apache2.conf: No such file or directory".

### Changed

- **Installer:** `install_tools_scripts.sh` bumped to `1.0.1` and updated to fetch a fuller set of helper scripts and docs, and attempt to fetch accompanying `.sha256` checksum files when available.
- **lsregistration helper:** `perfSONAR-update-lsregistration.sh` now supports non-container (RPM) installs more robustly by attempting to restart the `perfsonar-lsregistrationdaemon` service name where present and falling back to `lsregistrationdaemon`, and will prefer the `perfsonar-` prefixed unit when restarting.
- **lsregistration helper:** Clarified `save` vs `extract` usage (save writes a raw `.conf` file; extract produces an executable restore script), and the `extract` output now attempts to apply `restorecon` to fix SELinux labels when run on hosts. The updater will attempt a `restorecon` after writing configuration locally or into a container when `restorecon` is available.

### Notes

- The `docs/perfsonar/tools_scripts` directory now includes updated `.sha256` checksum files for modified scripts. See the PR for details.
- testpoint-entrypoint-wrapper.sh checksum updated: `76f49ce6... → abf71262...`

## [1.1.3] - 2025-12-06

### Fixed

- Corrected IOMMU audit messaging to suggest `grubby` for BLS systems (EL9+) and `grub2-mkconfig`/`update-grub` for legacy systems. Also bumped `fasterdata-tuning.sh` to v1.1.3 and updated site copy + checksums.

### Notes

- This is a minor documentation & diagnostic improvement; no new behavioral changes beyond clearer messaging and version bump.
