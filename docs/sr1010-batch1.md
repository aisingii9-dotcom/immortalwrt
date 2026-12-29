# SR1010 batch 1: CI, secure defaults, CPU-path tuning, slim image

This note records what changed relative to the upstream image and how
to undo each piece. Nothing here needs a reflash to revert; every
default is a UCI option or an optional package.

## CI

`.github/workflows/build-sr1010.yml` builds
`configs/zte_zx279133_sr1010_squashfs.config` on GitHub Actions
(push to `master`/`sr1010-batch1`, or manual dispatch). The artifact
contains the `.bin`, `SHA256SUMS.txt`, the effective `.config`, the
build log and the optional (`=m`) packages under `packages/`.
The `zte_mesh` feed is pinned to a commit like the other feeds.

## Secure defaults (first boot, once)

Applied by `uci-defaults/97-sr1010-security`, guarded by the
`sr1010_security_v1` marker in `/etc/config/system` (preserved by
sysupgrade, cleared by factory reset):

| Item | Default now | Turn it back on |
| --- | --- | --- |
| ZTE Mesh controller | off (`zte_mesh.main.enabled=0`) | LuCI Network > ZTE Mesh, set your own SSID/password first |
| Firmware auto-check | off (`fwupdate.main.auto_check=0`) | LuCI System > Firmware Update |
| SSH | LAN interface only (`dropbear.main.Interface=lan`) | `uci set dropbear.main.Interface=wan` (not recommended) |
| LuCI/uhttpd | bound to the LAN address, rebound by hotplug on LAN address change | `uci set sr1010-tuning.main.luci_lan_only=0`, then restore `uhttpd.main.listen_http` |
| Firewall WAN zone | input REJECT | LuCI Network > Firewall |

Root password: the image still ships with an empty root password so
the owner can log in the first time, but the first interactive login
(SSH, serial console, LuCI web terminal) now runs `passwd` and does
not hand over a shell until a password is set
(`etc/profile.d/01-sr1010-force-password.sh`). Non-interactive SSH
commands and failsafe mode are not blocked, so recovery keeps working.
Set the password in LuCI as well if you log in there first; the shell
prompt only triggers while the password is still empty.

Note: binding uhttpd to the LAN IPv4 address means LuCI is no longer
reachable over IPv6 or via a WAN port-forward. That is intentional;
see the table above to revert.

## CPU-path tuning

Hardware flow offloading already handles forwarded/NAT traffic. The
tuning targets locally terminated traffic (dae/proxies, LuCI, SMB,
WireGuard) on the two Cortex-A53 cores. Knobs live in
`/etc/config/sr1010-tuning`; `/etc/init.d/sr1010-tuning apply`
re-applies them, and a net hotplug script re-applies on interface
appearance.

- CPUFreq governor `schedutil` (kernel default was `userspace`).
  Set by `uci-defaults/96-sr1010-tuning` (`cpufreq.cpufreq.governor0`)
  and enforced by the tuning init script.
- IRQ affinity: NIC IRQs that are still unpinned are split between
  CPU0/CPU1. IRQs the driver already pinned (the two RX queues) are
  left alone.
- RPS `rps_cpus=3` + per-queue `rps_flow_cnt=4096`,
  `net.core.rps_sock_flow_entries=8192`; XPS TX queues pinned
  alternately to CPU0/CPU1. netifd packet steering stays off so the
  two mechanisms do not fight.
- zram swap 192 MB, lz4 (`zram-swap` in the image,
  `system.@system[0].zram_size_mb/zram_comp_algo`). Check with
  `cat /sys/block/zram0/mm_stat` and `free`.
- Conntrack: table 65536 (existing), buckets 16384, established
  timeout 7200 s (was 5 days), short timeouts for transient states
  (`etc/sysctl.d/13-sr1010-tuning.conf`). Long-lived connections with
  keepalives are unaffected.

Verify on the router:

```sh
cat /sys/devices/system/cpu/cpufreq/policy0/scaling_governor
grep -iE 'eth|npu' /proc/interrupts
cat /sys/class/net/br-lan/queues/rx-0/rps_cpus
uci get zte_mesh.main.enabled; uci get fwupdate.main.auto_check
uci get uhttpd.main.listen_http; uci get dropbear.main.Interface
sysctl net.netfilter.nf_conntrack_max net.netfilter.nf_conntrack_tcp_timeout_established
```

## Slim image: optional packages

These moved from `=y` to `=m`. They are still built by CI and shipped
in the artifact under `packages/`; install with
`apk add --allow-untrusted ./<pkg>.apk` (plus its dependencies from
the same directory), or from a package feed if one is published.
Design + Bootstrap themes remain in the image.

- `luci-theme-argon`, `luci-app-argon-config`, `luci-theme-aerowrt`
- `luci-app-ksmbd`, `ksmbd-server`, `wsdd2`
- `zerotier`, `luci-app-zerotier`
- `luci-app-mwan3`, `mwan3`, `luci-app-syncdial`
- `omcproxy`, `luci-app-omcproxy`, `mcfast`
- `iperf3` (for the benchmark script)

## Benchmark

`scripts/sr1010-bench.sh -s <lan-host-ip>` runs iperf3 single-stream
and 4-stream tests and records CPU/IRQ/memory/temperature/conntrack
snapshots before and after each run. Install iperf3 first
(`apk add iperf3`). Compare the before/after `/proc/stat` and
interrupt deltas to confirm both cores carry locally terminated load.
