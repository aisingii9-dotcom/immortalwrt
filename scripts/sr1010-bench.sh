#!/bin/sh
# SPDX-License-Identifier: GPL-2.0-only
#
# SR1010 baseline benchmark: iperf3 single-stream and 4-stream, with
# CPU / temperature / memory / IRQ snapshots before and after each run.
#
# Run it on the router (SSH) against an iperf3 server on a wired LAN
# host, or on a LAN host against `iperf3 -s` on the router. The first
# measures the router as a TCP endpoint (the CPU-bound path dae and
# other proxies take); forwarded/NAT traffic is hardware-offloaded and
# should be measured through the router between two LAN/WAN hosts.
#
# Usage:
#   sr1010-bench.sh -s <server-ip> [-t seconds] [-R] [-o outdir]
#     -s  iperf3 server address (required)
#     -t  seconds per test (default 30)
#     -R  reverse mode (server sends, this side receives)
#     -o  output directory (default ./sr1010-bench-<timestamp>)
#
# iperf3 is an optional package in the SR1010 image; install it first:
#   apk update && apk add iperf3
# or from the CI artifact: apk add --allow-untrusted ./iperf3-*.apk

set -u

SERVER=""
DURATION=30
REVERSE=""
OUTDIR=""

while [ $# -gt 0 ]; do
	case "$1" in
		-s) SERVER="$2"; shift 2 ;;
		-t) DURATION="$2"; shift 2 ;;
		-R) REVERSE="-R"; shift ;;
		-o) OUTDIR="$2"; shift 2 ;;
		-h|--help) sed -n '3,30p' "$0"; exit 0 ;;
		*) echo "unknown option: $1" >&2; exit 2 ;;
	esac
done

[ -n "$SERVER" ] || { echo "error: -s <server-ip> is required" >&2; exit 2; }
command -v iperf3 >/dev/null 2>&1 || {
	echo "error: iperf3 not found. Install it: apk update && apk add iperf3" >&2
	exit 1
}

[ -n "$OUTDIR" ] || OUTDIR="./sr1010-bench-$(date +%Y%m%d-%H%M%S)"
mkdir -p "$OUTDIR" || exit 1

snapshot() {
	# $1 = label
	{
		echo "== $1 $(date '+%Y-%m-%d %H:%M:%S')"
		echo "-- uptime/load"; cat /proc/uptime; cat /proc/loadavg
		echo "-- cpu stat"; grep -E '^cpu' /proc/stat
		echo "-- interrupts (net)"; grep -iE 'eth|npu|rtl|zx279133|lan|wan' /proc/interrupts || true
		echo "-- memory"; grep -E 'MemTotal|MemFree|MemAvailable|Buffers|Cached|SwapTotal|SwapFree' /proc/meminfo
		echo "-- conntrack"; cat /proc/sys/net/netfilter/nf_conntrack_count 2>/dev/null || true
		echo "-- thermal"
		for z in /sys/class/thermal/thermal_zone*; do
			[ -d "$z" ] || continue
			echo "$z type=$(cat "$z/type" 2>/dev/null) temp_mC=$(cat "$z/temp" 2>/dev/null)"
		done
		echo "-- cpufreq"
		for p in /sys/devices/system/cpu/cpufreq/policy*; do
			[ -d "$p" ] || continue
			echo "$p governor=$(cat "$p/scaling_governor" 2>/dev/null) freq_kHz=$(cat "$p/scaling_cur_freq" 2>/dev/null)"
		done
		echo "-- zram"; cat /sys/block/zram0/mm_stat 2>/dev/null || echo "no zram0"
	} > "$OUTDIR/snapshot-$1.txt" 2>&1
}

run_test() {
	# $1 = label, $2 = parallel streams
	echo "== iperf3 $1 ($2 stream(s), ${DURATION}s, server $SERVER $REVERSE)"
	snapshot "before-$1"
	iperf3 -c "$SERVER" -t "$DURATION" -P "$2" $REVERSE \
		> "$OUTDIR/iperf3-$1.txt" 2>&1
	rc=$?
	snapshot "after-$1"
	grep -E 'sender|receiver' "$OUTDIR/iperf3-$1.txt" || cat "$OUTDIR/iperf3-$1.txt"
	[ "$rc" -eq 0 ] || echo "warning: iperf3 $1 exited $rc (see $OUTDIR/iperf3-$1.txt)"
}

{
	echo "SR1010 baseline benchmark"
	echo "date: $(date '+%Y-%m-%d %H:%M:%S %Z')"
	echo "host: $(uname -a)"
	echo "server: $SERVER duration: ${DURATION}s reverse: ${REVERSE:-no}"
	[ -f /etc/openwrt_release ] && cat /etc/openwrt_release
} > "$OUTDIR/summary.txt"

run_test single 1
run_test four 4

{
	echo
	echo "== results"
	grep -H -E 'sender|receiver' "$OUTDIR"/iperf3-*.txt || true
	echo
	echo "Snapshots: snapshot-before-*.txt / snapshot-after-*.txt"
	echo "Compare CPU stat and interrupt deltas between before/after to"
	echo "see whether both cores carried the load."
} >> "$OUTDIR/summary.txt"

cat "$OUTDIR/summary.txt"
echo "Full output in $OUTDIR"
