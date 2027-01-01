# Fasterdata Host & Network Tuning (EL9)

This page documents `fasterdata-tuning.sh`, a script that audits and optionally applies ESnet Fasterdata-inspired host
and NIC tuning recommendations for Enterprise Linux 9.

Script: `docs/perfsonar/tools_scripts/fasterdata-tuning.sh`

## Purpose

The `fasterdata-tuning.sh` script helps network administrators optimize Enterprise Linux 9 systems for high-throughput data transfers by:

- **Auditing** current system configuration against ESnet Fasterdata best practices
- **Applying** recommended tuning automatically with safe defaults
- **Testing** different configurations via save/restore state management (v1.2.0+)
- **Persisting** settings across reboots via systemd and sysctl.d

Recommended for perfSONAR testpoints, Data Transfer Nodes (DTNs), and dedicated high-performance networking hosts.

## Download & Install

You can download the script directly from the website or GitHub raw URL and install it locally for repeated use:

```bash
# Download via curl to a system location and make it executable
sudo curl -L -o /usr/local/bin/fasterdata-tuning.sh https://raw.githubusercontent.com/osg-htc/networking/master/docs/perfsonar/tools_scripts/fasterdata-tuning.sh
sudo chmod +x /usr/local/bin/fasterdata-tuning.sh

# Or download directly from the site (if published):
sudo curl -L -o /usr/local/bin/fasterdata-tuning.sh https://osg-htc.org/networking/perfsonar/tools_scripts/fasterdata-tuning.sh
sudo chmod +x /usr/local/bin/fasterdata-tuning.sh
```

## Verify the checksum (optional)

To verify script integrity, compare the downloaded file with the provided SHA256 checksum:

```bash
# Download script and checksum
curl -L -o /tmp/fasterdata-tuning.sh \
  https://raw.githubusercontent.com/osg-htc/networking/master/docs/perfsonar/tools_scripts/fasterdata-tuning.sh
curl -L -o /tmp/fasterdata-tuning.sh.sha256 \
  https://raw.githubusercontent.com/osg-htc/networking/master/docs/perfsonar/tools_scripts/fasterdata-tuning.sh.sha256

# Verify checksum
sha256sum -c /tmp/fasterdata-tuning.sh.sha256
```

Expected output: `fasterdata-tuning.sh: OK`

**Note:** The checksum file is manually maintained and updated with each script release.

## Why use this script?

This script packages ESnet Fasterdata best practices into an audit/apply helper that:

- Provides a non-invasive audit mode to compare current host settings against Fasterdata recommendations tailored by NIC speed and host role (measurement vs DTN).

- Centralizes recommended sysctl tuning for high-throughput, long-distance transfers (buffer sizing, qdisc, congestion control), reducing guesswork and manual errors.

- Applies and persists sysctl settings in `/etc/sysctl.d/90-fasterdata.conf` and helps persist per-NIC settings (ethtool) via a `systemd` oneshot service; it also checks for problematic driver versions and provides vendor-specific guidance.

- For DTN nodes: Supports TCP pacing via `fq` by default, with an optional interface cap via `tbf` when policy or constraints require it.

## Who should use it?

- perfSONAR testpoints, dedicated DTNs and other throughput-focused hosts on EL9 where you control the host configuration.

- NOT for multi-tenant or general-purpose interactive servers without prior review — these sysctl changes can affect other services.

## Verification & Basic checks

After running the script (audit or apply), verify key settings:

```
# Sysctl
sysctl net.core.rmem_max net.core.wmem_max net.core.netdev_max_backlog net.core.default_qdisc
# Tuned active profile
tuned-adm active || echo "tuned-adm not present"
# Per NIC checks
ethtool -k <iface> # offload features
ethtool -g <iface> # ring buffer sizes
tc qdisc show dev <iface>
# Verify IOMMU in kernel cmdline
cat /proc/cmdline | grep -E "iommu=pt|intel_iommu=on|amd_iommu=on"
```

## Security & safety

- Always test in a staging environment first. Use `--mode audit` to review before applying.

- The `iommu` and `SMT` settings are environment-sensitive: IOMMU changes require GRUB kernel cmdline edits and a reboot. The script only suggests GRUB edits and does not automatically change the bootloader.

- If you require automated GRUB edits or SMT toggles, those should be opt-in with thorough confirmation prompts and recovery steps.

## Usage

**Quick Usage:**

```bash
# Audit mode (no changes)
/usr/local/bin/fasterdata-tuning.sh --mode audit --target measurement

# Apply tuning (requires root)
sudo /usr/local/bin/fasterdata-tuning.sh --mode apply --target dtn

# Apply with specific interfaces
sudo /usr/local/bin/fasterdata-tuning.sh --mode apply --target measurement --ifaces "ens1f0np0,ens1f1np1"

# Apply with packet pacing (fq by default)
sudo /usr/local/bin/fasterdata-tuning.sh --mode apply --target dtn --apply-packet-pacing

# Apply with explicit interface cap using tbf
sudo /usr/local/bin/fasterdata-tuning.sh --mode apply --target dtn --apply-packet-pacing --tbf-cap-rate 20gbit

# Audit packet pacing settings
/usr/local/bin/fasterdata-tuning.sh --mode audit --target dtn
```

Notes
-----
- IOMMU: The script checks whether `iommu=pt` plus vendor-specific flags (`intel_iommu=on` or `amd_iommu=on`) are present. When you run with `--apply-iommu` and `--mode apply`, the script will optionally back up `/etc/default/grub`, append the appropriate IOMMU flags (or use values provided via `--iommu-args`) and regenerate GRUB (using `grubby` or `grub2-mkconfig` where available). Use `--dry-run` to preview the GRUB changes. You may also set `--iommu-args "intel_iommu=on iommu=pt"` to provide custom boot args.
- SMT: If `smt/control` says `on` but no core runs two threads, the audit says so; SMT is then probably disabled in the BIOS. The script detects SMT status and suggests commands to toggle runtime SMT; persistence requires GRUB edits (kernel cmdline). It does not toggle SMT by default.
- Apply mode writes to `/etc/sysctl.d/90-fasterdata.conf` and creates `/etc/systemd/system/ethtool-persist.service` when necessary.
- BBR: if `tcp_bbr` is only available as an unloaded module, apply mode loads it and writes `/etc/modules-load.d/bbr.conf`.
- Bonds and VLANs: the audit checks packet pacing on the physical NICs below them. Apply mode sets `fq` on each queue of a multi-queue NIC (`mq` with `fq`), so that the queues do not share one lock and one packet limit. A multi-queue NIC is shown as `mq(fq)` when all its queues use `fq`, which counts as paced. `fq_codel` does not pace packets. BBR flows are still paced without `fq`, because TCP does it itself; the audit then only recommends `fq`.
- One `fq` for all queues: if `fq` cannot be set on each queue, apply keeps a single `fq` for the whole NIC and warns. That still paces, so the exit status stays 0. The audit reports this layout too, for example on hosts tuned with a version before v1.3.17; run apply again to change it.
- Qdisc drops: the audit reports packets that the host's own qdiscs dropped, if they are more than 0.001% of the packets, and how many of them exceeded the per-flow limit of `fq`. The counters start when the qdisc is created. In `--json`, each interface has them as `qdisc_sent_packets`, `qdisc_drops` and `fq_flow_limit_drops`. See [fq Drops Packets](../packet-pacing.md#issue-fq-drops-packets).
- **Packet Pacing (DTN only):** For Data Transfer Node targets, the script can apply token bucket filter (tbf) qdisc to pace outgoing traffic. This is recommended when a DTN node handles multiple simultaneous transfers where the effective transfer rate is limited by the minimum of: source read rate, network bandwidth, and destination write rate. See the `--apply-packet-pacing` and `--packet-pacing-rate` flags below. For detailed information on why packet pacing is important and how it works, see the separate [Packet Pacing guide](../packet-pacing.md).

Optional apply flags (use with `--mode apply`):

- `--group GROUP[,GROUP]`: Apply only the named groups of settings. See [Apply one group at a time](#apply-one-group-at-a-time).
- `--apply-rings`: Raise the RX and TX ring buffers to the NIC's maximum, now and at boot (through `ethtool-persist.service`). Without it, the audit reports small rings but apply does not change them. Resizing rings can briefly drop the link on some NICs, so use it in a maintenance window. Give the option on every later apply run too: each run rewrites the boot service.
- `--lower-buffers`: Also lower `rmem_max`, `wmem_max` and the maxima of `tcp_rmem`/`tcp_wmem` when they are above the recommendation. By default larger values are kept, and the audit shows them as `>= rec`. Use it when switching a host from a larger profile to a smaller one (for example `measurement` to `dtn`). With `--mode audit`, larger values are counted as mismatches.
- `--apply-packet-pacing`: Enable packet pacing for DTN interfaces. By default, uses `fq` (Linux TCP pacing) — preferred.
- `--use-tbf-cap`: Use `tbf` to apply an interface rate cap instead of `fq`. If no `--tbf-cap-rate` is provided, a default of ~90% of link speed is used, or no cap if the link speed is unknown.
- `--tbf-cap-rate RATE`: Explicit `tbf` cap for the whole interface, in bits per second (e.g., `20gbit` or `20gbps`). Implies `--use-tbf-cap`. Deprecated alias: `--packet-pacing-rate`.
- `--apply-iommu`: Edit GRUB to add `iommu=pt` and vendor-specific flags (e.g., `intel_iommu=on iommu=pt`) to the kernel cmdline and regenerate GRUB. On EL9/BLS systems the script will use `grubby` to update kernel entries; otherwise it falls back to `grub2-mkconfig -o /boot/grub2/grub.cfg` or `update-grub` as available. Requires confirmation or `--yes` to skip the interactive prompt.
- `--iommu-args ARGS`: Provide custom kernel cmdline arguments to apply for IOMMU (e.g., `intel_iommu=on iommu=pt`). When set, these args override vendor-appropriate defaults.
- `--apply-smt on|off`: Toggle SMT state at runtime. Requires `--mode apply`. Example: `--apply-smt off`.
- `--persist-smt`: If set along with `--apply-smt`, also persist the change via GRUB edits (`nosmt` applied/removed).
- `--yes`: Skip interactive confirmations; use with caution.
- `--dry-run`: Preview the exact GRUB, sysctl, tc, and sysfs commands that would be run without actually applying them. Useful for audits and CI checks.

**Examples:**

```bash
# Preview IOMMU changes (dry-run)
sudo /usr/local/bin/fasterdata-tuning.sh --mode apply --apply-iommu --dry-run

# Apply with custom IOMMU args
sudo /usr/local/bin/fasterdata-tuning.sh --mode apply --apply-iommu --iommu-args "intel_iommu=on iommu=pt" --yes
```

## Apply one group at a time

By default, `--mode apply` changes everything it recommends. To find out which change helps or hurts, use `--group` to apply only part of it:

| Group | What it changes |
| --- | --- |
| `buffers` | `rmem_max`, `wmem_max`, `rmem_default`, `wmem_default`, `tcp_rmem`, `tcp_wmem` |
| `queues` | `netdev_max_backlog`, `txqueuelen` |
| `nic` | Offloads; ring buffers with `--apply-rings`; MTU with `--apply-jumbo` |
| `pacing` | `default_qdisc` and the qdisc of each interface: `fq` (on each queue of a multi-queue NIC), or `tbf` with `--apply-packet-pacing --use-tbf-cap` |
| `cc` | Congestion control (BBR, or the one given with `--apply-tcp-cc`), MTU probing, window scaling, timestamps, SACK |
| `host` | `tuned` profile and CPU governor |
| `boot` | Only what `--apply-iommu` and `--apply-smt` ask for |

```bash
S=/usr/local/bin/fasterdata-tuning.sh
sudo $S --save-state --label baseline
sudo $S --mode apply --target dtn --group buffers --dry-run   # list the changes
sudo $S --mode apply --target dtn --group buffers
# ... measure ...
sudo $S --restore-state baseline --yes
sudo $S --mode apply --target dtn --group queues
```

- Groups add up: without a restore in between, settings from an earlier group stay in place.
- An option for a group that is not selected is an error, for example `--group buffers --apply-rings`.
- To compare BBR with CUBIC, run `--group cc --apply-tcp-cc bbr` and then `--group cc --apply-tcp-cc cubic`. Only new connections use the new setting. Keep the same qdisc for both.
- The `host` group can also change TCP buffers, because the `network-throughput` profile of `tuned` sets `tcp_rmem` and `tcp_wmem`.
- With `fq` or `fq_codel`, the kernel does not use `txqueuelen`, so in the `queues` group only `netdev_max_backlog` has an effect there.

## State Management: Save & Restore Configurations {#state-management-save--restore-configurations}

**NEW in v1.2.0**: The script now supports saving and restoring system state for testing different tuning configurations.

### Quick testing workflow

**TL;DR**: Save baseline → Apply tuning → Test → Restore → Compare

```bash
# Save baseline state
sudo /usr/local/bin/fasterdata-tuning.sh --save-state --label baseline

# Apply tuning
sudo /usr/local/bin/fasterdata-tuning.sh --mode apply --target measurement --yes

# Run your performance tests here (iperf3, perfSONAR tests, etc.)

# Restore baseline
sudo /usr/local/bin/fasterdata-tuning.sh --restore-state baseline --yes

# Compare configurations
/usr/local/bin/fasterdata-tuning.sh --diff-state baseline
```

**For detailed step-by-step workflow with multiple tuning profiles, see [Example Performance Testing Workflow](#example-performance-testing-workflow) below.**

### Why use save/restore?

When testing performance with different tuning configurations, you need to:

1. Save your baseline (pre-tuning) configuration
2. Apply tuning changes
3. Test performance
4. Restore the baseline to test alternative configurations
5. Compare results

The save/restore functionality captures all settings that `--mode apply` modifies, including:

- Sysctl parameters (TCP buffers, congestion control and the allowed algorithms, etc.)
- Per-interface settings (txqueuelen, MTU, ring buffers, each offload, qdiscs with their options)
- Configuration files (`/etc/sysctl.d/90-fasterdata.conf`, `/etc/systemd/system/ethtool-persist.service`, `/etc/modules-load.d/bbr.conf`) and whether `tcp_bbr` is loaded
- CPU governor settings
- Tuned profile
- SMT (Simultaneous Multithreading) state

**Note**: GRUB/boot configuration (IOMMU, persistent SMT) is not saved/restored as it requires a reboot to take effect.

### Save Current State

Save the current system configuration before making changes:

```bash
# Save state with a descriptive label (requires root)
sudo /usr/local/bin/fasterdata-tuning.sh --save-state --label baseline

# Save state with automatic timestamp
sudo /usr/local/bin/fasterdata-tuning.sh --save-state
```

State files are stored in: `/var/lib/fasterdata-tuning/saved-states/`

### Auto-save Before Apply

Automatically save the current state before applying changes:

```bash
# Apply tuning and auto-save the pre-apply state
sudo /usr/local/bin/fasterdata-tuning.sh --mode apply --target measurement --auto-save-before --label pre-tuning
```

### List Saved States

View all saved configuration states:

```bash
/usr/local/bin/fasterdata-tuning.sh --list-states
```

Example output:

```
Saved States:
=============

File: 20251210-143000-baseline.json
  Timestamp: 2025-12-10T14:30:00Z
  Label: baseline
  Hostname: perfsonar.example.org
  Path: /var/lib/fasterdata-tuning/saved-states/20251210-143000-baseline.json

File: 20251210-150000-tuned-measurement.json
  Timestamp: 2025-12-10T15:00:00Z
  Label: tuned-measurement
  Hostname: perfsonar.example.org
  Path: /var/lib/fasterdata-tuning/saved-states/20251210-150000-tuned-measurement.json
```

### Compare Current vs Saved State

Show differences between current configuration and a saved state. Everything in the state file is compared:

```bash
# Compare using label
/usr/local/bin/fasterdata-tuning.sh --diff-state baseline

# Compare using filename
/usr/local/bin/fasterdata-tuning.sh --diff-state 20251210-143000-baseline.json
```

### Restore State

Restore a previously saved configuration:

```bash
# Restore using label (requires root)
sudo /usr/local/bin/fasterdata-tuning.sh --restore-state baseline --yes

# Restore using filename (with interactive confirmation)
sudo /usr/local/bin/fasterdata-tuning.sh --restore-state 20251210-143000-baseline.json
```

The restore process:

1. Validates the state file exists and is valid JSON
2. Warns if restoring from a different hostname
3. Prompts for confirmation (unless `--yes` specified)
4. Restores all saved settings:
   - Sysctl parameters (runtime)
   - Configuration files
   - Per-interface settings
   - CPU governor
   - Tuned profile
5. Reports success/failure for each component
6. Compares the host with the saved state and lists every setting that still differs

The exit status is 0 if everything matches and 2 if something still differs (or could not be compared), so a test script can stop there. For example, a NIC may refuse a value:

```
[WARN] State restored, but these settings differ from the saved state:
  ens1f0np0 mtu: 9000 (saved: 9216)
```

A `tcp_bbr` module that is still in use stays loaded until the next reboot. This is not counted as a difference; `bbr` is removed from the allowed algorithms if it was not there before.

State files from before v1.3.17 do not have qdisc options, single offloads or the allowed algorithms, so these are neither restored nor compared. Save a new state after upgrading.

### Delete Saved State

Remove a saved state file:

```bash
# Delete using label (requires root)
sudo /usr/local/bin/fasterdata-tuning.sh --delete-state baseline --yes

# Delete using filename (with interactive confirmation)
sudo /usr/local/bin/fasterdata-tuning.sh --delete-state 20251210-143000-baseline.json
```

### Example Performance Testing Workflow

Complete workflow for testing before/after tuning:

```bash
# 1. Save baseline configuration
sudo /usr/local/bin/fasterdata-tuning.sh --save-state --label baseline

# 2. Run baseline performance tests
# ... run your perfSONAR tests, iperf3, etc ...

# 3. Apply tuning with auto-save
sudo /usr/local/bin/fasterdata-tuning.sh --mode apply --target measurement --auto-save-before --label pre-measurement-tuning

# 4. Run tests with tuned configuration
# ... run your perfSONAR tests, iperf3, etc ...

# 5. Compare configurations
/usr/local/bin/fasterdata-tuning.sh --diff-state baseline

# 6. Try alternative tuning (e.g., DTN profile)
sudo /usr/local/bin/fasterdata-tuning.sh --restore-state baseline --yes
sudo /usr/local/bin/fasterdata-tuning.sh --mode apply --target dtn --auto-save-before --label pre-dtn-tuning

# 7. Run tests with DTN tuning
# ... run your perfSONAR tests, iperf3, etc ...

# 8. Restore to baseline when done
sudo /usr/local/bin/fasterdata-tuning.sh --restore-state baseline --yes

# 9. Verify restoration
/usr/local/bin/fasterdata-tuning.sh --mode audit
```

### State management caveats

**What is and is not saved/restored:**

| Component | Saved/Restored | Notes |
|-----------|----------------|-------|
| Sysctl parameters | ✅ Yes | Runtime values (TCP buffers, congestion control, etc.) |
| Configuration files | ✅ Yes | `/etc/sysctl.d/90-fasterdata.conf`, systemd services |
| Per-interface settings | ✅ Yes | txqueuelen, MTU, ring buffers, offload features, qdisc |
| CPU governor | ✅ Yes | Runtime setting |
| SMT state | ✅ Yes | Runtime setting |
| Tuned profile | ✅ Yes | Active profile |
| `tcp_bbr` kernel module | ✅ Yes | Whether it is loaded, and `/etc/modules-load.d/bbr.conf` |
| GRUB kernel cmdline | ❌ No | Requires reboot (IOMMU, persistent nosmt); not suitable for testing cycles |
| Kernel module parameters | ❌ No | Out of scope |
| Firewall rules | ❌ No | Not modified by this script |
| Network interfaces | ❌ No | Interface creation/deletion not supported |

**Important limitations:**

1. **Hardware-dependent**: State files saved before v1.3.13 do not contain the ring buffer sizes. Ring buffer sizes are limited by NIC hardware; restoration may fail if hardware doesn't support saved values
2. **Hostname-specific**: Restoring a state from a different hostname will trigger a warning but proceed
3. **NetworkManager**: Connection modifications may cause brief network interruptions
4. **Side effects**: Changing tuned profile may modify additional sysctls not tracked by this script
5. **Requires python3**: State save/restore operations require python3 for JSON processing

### State file format

State files are stored as JSON in `/var/lib/fasterdata-tuning/saved-states/` with the following structure:

- **Metadata**: Timestamp, hostname, kernel version, label, creator version
- **Sysctl values**: All tracked network tuning parameters
- **Configuration files**: Base64-encoded content with backup paths
- **Per-interface settings**: MTU, txqueuelen, qdisc, ethtool features, ring buffers, NetworkManager connection info
- **System settings**: CPU governor, SMT state, tuned profile
- **Warnings**: List of restoration limitations

Backup copies of modified files are stored in `/var/lib/fasterdata-tuning/backups/`.

## Reference and source

- Source script: `docs/perfsonar/tools_scripts/fasterdata-tuning.sh`
- Fasterdata docs: https://fasterdata.es.net/host-tuning/
- DTN tuning and packet pacing guidance: https://fasterdata.es.net/DTN/tuning/

If you use this script as part of a host onboarding flow, ensure you test it in a VM or staging host before applying to production hosts.
