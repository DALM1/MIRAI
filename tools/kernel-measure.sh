#!/bin/sh
#
# MIRAI — harnais de mesure du noyau
#
# Objectif : produire un relevé de mesures reproductible pour comparer les
# itérations du noyau MIRAI (référence vs passes soustractives), conformément
# à la règle « mesurer avant de retirer » (kernel/config/README.md).
#
# À exécuter DANS la VM FreeBSD. Aucune écriture en dehors de MIRAI_MEASURE_LOG.
#
# Usage :
#   kernel-measure.sh [label]
#
# Variables :
#   MIRAI_MEASURE_LOG   fichier auquel ajouter le relevé (sinon : sortie standard)
#
# Le temps de compilation n'est pas mesuré ici : il est relevé par l'étape de
# build elle-même (`time make ... buildkernel`).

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

# --- Collecte --------------------------------------------------------------
kernel_path="$(sysctl -n kern.bootfile 2>/dev/null || echo /boot/kernel/kernel)"
kernel_size="$(stat -f %z "$kernel_path" 2>/dev/null || echo 0)"

src_rev="inconnue"
if [ -d /usr/src/.git ]; then
	src_rev="$(git -C /usr/src rev-parse --short HEAD 2>/dev/null || echo inconnue)"
fi

physmem="$(sysctl -n hw.physmem 2>/dev/null || echo 0)"
ncpu="$(sysctl -n hw.ncpu 2>/dev/null || echo 0)"
pagesize="$(sysctl -n hw.pagesize 2>/dev/null || echo 4096)"
free_pages="$(sysctl -n vm.stats.vm.v_free_count 2>/dev/null || echo 0)"
free_bytes=$(( free_pages * pagesize ))

mod_count="$(kldstat 2>/dev/null | awk 'NR > 1 { n++ } END { print n + 0 }')"

boottime="$(sysctl -n kern.boottime 2>/dev/null || echo inconnu)"

# --- Relevé ----------------------------------------------------------------
emit ""
emit "## Mesure — $label"
emit "date            $(date -u +%Y-%m-%dT%H:%M:%SZ)"
emit "release         $(uname -srp)"
emit "ident           $(uname -i)"
emit "bootfile        $kernel_path"
emit "taille noyau    $(hum "$kernel_size") ($kernel_size octets)"
emit "révision src    $src_rev"
emit "cpu / mem       ${ncpu} vCPU / $(hum "$physmem")"
emit "mémoire libre   $(hum "$free_bytes")"
emit "modules         $mod_count"
emit "boottime        $boottime"
