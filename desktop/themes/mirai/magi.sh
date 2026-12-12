#!/bin/sh
#
# MIRAI — console d'ambiance MAGI (NERV).
#
# Écran animé, à lancer en plein écran dans le terminal (voir le raccourci
# Mod4+Maj+m de sway.conf) :
#
#   foot -c /usr/local/etc/mirai/theme/foot.ini -F sh /usr/local/etc/mirai/theme/magi.sh
#
# Les trois cœurs (MELCHIOR, BALTHASAR, CASPER) reprennent la nomenclature de
# la « MAGI » : trois superordinateurs qui votent. Ici ils battent la mesure du
# système — télémétrie factice, à but décoratif, sans effet sur la machine.
#
# Contraintes : shell POSIX, aucune dépendance externe (le rendu de la session
# est logiciel ; on n'appelle donc rien d'autre que « sleep »).
#
# Rendu : chaque trame est peinte à partir du coin haut-gauche ; chaque ligne
# se termine par « efface jusqu'en fin de ligne » (\033[K) et l'écran sous le
# curseur est effacé en fin de trame (\033[J). Sans cela, une ligne plus courte
# que la précédente (ou un redimensionnement initial de foot) laisserait des
# résidus à l'écran. Le curseur est masqué pendant l'animation.
#
# Usage : sh magi.sh

O=$(printf '\033[38;2;255;106;0m')    # orange NERV
A=$(printf '\033[38;2;255;158;0m')    # ambre
C=$(printf '\033[38;2;34;211;238m')   # cyan (Wired)
D=$(printf '\033[38;2;107;116;128m')  # gris estompé
AL=$(printf '\033[38;2;226;35;26m')   # alerte
B=$(printf '\033[1m')                 # gras
N=$(printf '\033[0m')                 # réinitialisation
K=$(printf '\033[K')                  # efface jusqu'en fin de ligne
J=$(printf '\033[J')                  # efface sous le curseur
HIDE=$(printf '\033[?25l')            # masque le curseur
SHOW=$(printf '\033[?25h')            # réaffiche le curseur

restore() {
	printf '%s%s' "$SHOW" "$N"
	exit 0
}
trap restore INT TERM HUP

# Effacement initial : une seule fois, puis on ne repositionne plus le curseur
# que par \033[H (le fond n'est jamais noirci en entier → pas de scintillement).
printf '\033[2J'
printf '%s' "$HIDE"

# Cadence : 5 images par seconde, motif déterministe (pas d'aléa) pour rester
# léger sous pixman.
i=0
while :; do
	a=$(( (i * 3) % 21 + 79 ))          # MELCHIOR   79..99
	b=$(( (i * 5 + 7) % 18 + 78 ))      # BALTHASAR  78..95
	c=$(( (i * 7 + 3) % 24 + 74 ))      # CASPER     74..97
	sync=$(( (i * 11) % 9 + 90 ))       # sync       90..98

	jauge() { # jauge <valeur 0..100> -> dix blocs, remplis au prorata
		f=$(( $1 / 10 ))
		out=''
		k=0
		while [ "$k" -lt 10 ]; do
			if [ "$k" -lt "$f" ]; then out="$out█"; else out="$out░"; fi
			k=$((k + 1))
		done
		printf '%s' "$out"
	}
	_st() { # _st <valeur> -> classe d'état (toujours sept caractères)
		if [ "$1" -ge 95 ]; then printf 'OPTIMAL'
		elif [ "$1" -ge 85 ]; then printf 'NOMINAL'
		else printf 'ACTIF  '; fi
	}

	printf '\033[H'

	printf '  %s%sMIRAI OS%s %s//%s %sMAGI SYSTEM%s        %s%sN E R V%s        %s%sPHASE 0%s%s\n' \
		"$O" "$B" "$N" "$D" "$N" "$A" "$N" "$D" "$B" "$N" "$D" "$N" "$K"
	printf '  %s────────────────────────────────────────────────────────────────────%s%s\n' "$D" "$N" "$K"
	printf '%s\n' "$K"
	printf '   %sMELCHIOR-1 %s  %s%s%s  %s%3s%%%s   %s%s%s%s\n' \
		"$O" "$N" "$C" "$(jauge "$a")" "$N" "$A" "$a" "$N" "$D" "$(_st "$a")" "$N" "$K"
	printf '   %sBALTHASAR-2%s  %s%s%s  %s%3s%%%s   %s%s%s%s\n' \
		"$A" "$N" "$C" "$(jauge "$b")" "$N" "$A" "$b" "$N" "$D" "$(_st "$b")" "$N" "$K"
	printf '   %sCASPER-3  %s  %s%s%s  %s%3s%%%s   %s%s%s%s\n' \
		"$A" "$N" "$C" "$(jauge "$c")" "$N" "$A" "$c" "$N" "$D" "$(_st "$c")" "$N" "$K"
	printf '%s\n' "$K"
	printf '  %s────────────────────────────────────────────────────────────────────%s%s\n' "$D" "$N" "$K"
	printf '   %sSYNC%s %s%3s%%%s    %sLOAD%s 0.%s%s%s    %sLIAISON%s %s%sSÉCURISÉE%s    %sIDENT%s 0x4D49524149%s\n' \
		"$D" "$N" "$C" "$sync" "$N" "$D" "$N" "$((i % 10))" "$((i % 10))" "$N" "$D" "$N" "$C" "$B" "$N" "$D" "$N" "$K"
	printf '%s\n' "$K"

	# Flux de messages : quatre lignes glissantes, motif déterministe.
	set -- \
		"uplink établi — handshake terminé" \
		"noyau MIRAI : intégrité vérifiée" \
		"pool ZFS : scrubbing inactif" \
		"Wired : aucun intrus détecté" \
		"compositor sway : couche background saine" \
		"magistère : consensus 3/3" \
		"pacman : dépôt mirai synchronisé" \
		"télémétrie : flux continu"
	# 8 messages, on affiche une fenêtre de 4 en tournant.
	j=1
	row=0
	for _ in 1 2 3 4; do
		idx=$(( (i + j) % 8 + 1 ))
		e=1
		for m in "$@"; do
			if [ "$e" -eq "$idx" ]; then
				if [ "$row" -eq 0 ]; then
					printf '   %s·%s %s%s%s%s\n' "$O" "$N" "$AL" "$m" "$N" "$K"
				else
					printf '   %s·%s %s%s%s%s\n' "$O" "$N" "$D" "$m" "$N" "$K"
				fi
			fi
			e=$((e + 1))
		done
		j=$((j + 1))
		row=$((row + 1))
	done

	printf '%s\n' "$K"
	printf '   %s[ Mod4+Maj+q pour quitter ]%s%s\n' "$D" "$N" "$K"
	printf '%s' "$J"

	i=$((i + 1))
	sleep 0.2
done
