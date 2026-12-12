#!/bin/sh
#
# MIRAI — graphical session measurement harness
#
# Goal: produce a reproducible reading of the memory footprint and CPU cost of
# the Wayland session (compositor, status bar, input method, telemetry console)
# so the weight of the desktop can be tracked across iterations — in the same
# spirit as tools/kernel-measure.sh.
#
# Run INSIDE the FreeBSD VM. Writes nothing except MIRAI_MEASURE_LOG.
#
# Usage:
#   session-measure.sh [label]
#
# Variables:
#   MIRAI_MEASURE_LOG    file to append the reading to (default: standard output)
#   MIRAI_SESSION_PROCS  space-separated process names to sample
#
# The reported CPU figure is a snapshot (a decaying average read from ps), not an
# integral: it compares one reading with another, it does not measure an
# absolute workload.

set -eu

label="${1:-reference}"

emit() {
	if [ -n "${MIRAI_MEASURE_LOG:-}" ]; then
		printf '%s\n' "$*" | tee -a "$MIRAI_MEASURE_LOG"
	else
		printf '%s\n' "$*"
	fi
}

hum() { # octets -> Mio
	awk -v b="$1" 'BEGIN { printf "%.1f Mio", b / 1048576 }'
}

# Session processes, in report order. Kept in a variable so a bench can narrow
# the focus to a subset without editing the script.
procs="${MIRAI_SESSION_PROCS:-sway waybar fcitx5 wayvnc mako mirai-wallpaper mirai-dash foot}"

# --- Collection ------------------------------------------------------------
physmem="$(sysctl -n hw.physmem 2>/dev/null || echo 0)"
ncpu="$(sysctl -n hw.ncpu 2>/dev/null || echo 0)"
pagesize="$(sysctl -n hw.pagesize 2>/dev/null || echo 4096)"
free_pages="$(sysctl -n vm.stats.vm.v_free_count 2>/dev/null || echo 0)"
inactive_pages="$(sysctl -n vm.stats.vm.v_inactive_count 2>/dev/null || echo 0)"
free_bytes=$(( (free_pages + inactive_pages) * pagesize ))
loadavg="$(sysctl -n vm.loadavg 2>/dev/null | tr -d '{}' | sed 's/^ *//' || echo inconnu)"

compositor="absent"
if command -v sway >/dev/null 2>&1; then
	compositor="$(sway --version 2>/dev/null | sed -n '1p' || echo inconnu)"
fi

# A single ps snapshot, reused for every process, so all rows describe the same
# instant. rss/vsz are in KiB; %cpu is ps' decaying average. (The "comm=," form
# collapses to a single column on this ps, so the header line is kept and
# skipped by matching the process name instead.)
snapshot="$(ps -axo comm,rss,vsz,%cpu 2>/dev/null || true)"

# --- Reading ---------------------------------------------------------------
emit ""
emit "## Mesure de session — $label"
emit "date            $(date -u +%Y-%m-%dT%H:%M:%SZ)"
emit "release         $(uname -srp)"
emit "compositor      $compositor"
emit "cpu / mem       ${ncpu} vCPU / $(hum "$physmem")"
emit "mémoire libre   $(hum "$free_bytes") (libre + inactive)"
emit "charge 1/5/15   $loadavg"
emit ""
emit "$(printf '%-14s %12s %12s %6s %3s' 'processus' 'rss' 'vsz' '%cpu' 'n')"

total_rss=0
found=0
for p in $procs; do
	stats="$(printf '%s\n' "$snapshot" | awk -v n="$p" '
		$1 == n { rss += $2; vsz += $3; cpu += $4; count++ }
		END { if (count) printf "%d %d %.1f %d", rss, vsz, cpu, count }')"
	if [ -n "$stats" ]; then
		# shellcheck disable=SC2086
		set -- $stats
		rss_bytes=$(( $1 * 1024 ))
		vsz_bytes=$(( $2 * 1024 ))
		cpu="$3"
		count="$4"
		total_rss=$(( total_rss + rss_bytes ))
		found=$(( found + 1 ))
		emit "$(printf '%-14s %12s %12s %6s %3s' "$p" "$(hum "$rss_bytes")" "$(hum "$vsz_bytes")" "$cpu" "$count")"
	else
		emit "$(printf '%-14s %12s' "$p" 'absent')"
	fi
done

share="n/a"
if [ "$physmem" -gt 0 ]; then
	share="$(awk -v r="$total_rss" -v m="$physmem" 'BEGIN { printf "%.1f%%", 100 * r / m }')"
fi
emit "$(printf '%-14s %12s   (%s de la mémoire physique, %s/%s actifs)' \
	'total session' "$(hum "$total_rss")" "$share" "$found" "$(printf '%s' "$procs" | wc -w | tr -d ' ')")"
