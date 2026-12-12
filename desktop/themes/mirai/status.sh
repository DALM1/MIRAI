#!/bin/sh
#
# MIRAI — télémétrie du bureau.
#
# Deux usages :
#   * alimente la barre d'état (waybar) en JSON : brand, kernel, be, pool, mods ;
#   * imprime le bandeau de session (console) : « motd ».
#
# Usage : status.sh [brand|kernel|be|pool|mods|net|motd]
#         status.sh anim <eq|wired|scan> [once]
#           -> animation : imprime une ligne JSON en boucle (la barre se
#              rafraîchit à chaque ligne). « once » n'affiche qu'une trame.
#
# Écrit pour être bon marché : quelques appels système, aucune dépendance
# externe (pas de jq). Les sorties JSON tiennent sur une seule ligne.

esc() { printf '%s' "$*" | sed -e 's/\\/\\\\/g' -e 's/"/\\"/g'; }

json() { # json <texte> <infobulle> <classe>
	printf '{"text":"%s","tooltip":"%s","class":"%s"}\n' "$(esc "$1")" "$(esc "$2")" "$3"
}

# --- Animations ------------------------------------------------------------
# Les modules animés de la barre tournent en continu : chaque ligne imprimée
# rafraîchit l'affichage. La boucle n'utilise que des commandes intégrées
# (printf/paramètres) hormis « sleep » : c'est indispensable sous pixman, où
# chaque processus supplémentaire se paie en CPU.
anim_render() { # anim_render <eq|wired|scan> <index>
	case "$1" in
	eq) # Analyse spectrale : six barres, motif en vague déterministe.
		s=''
		i=0
		while [ "$i" -lt 6 ]; do
			case $((($2 * 3 + i * 5) % 8)) in
			0) s="$s▁" ;; 1) s="$s▂" ;; 2) s="$s▃" ;; 3) s="$s▄" ;;
			4) s="$s▅" ;; 5) s="$s▆" ;; 6) s="$s▇" ;; *) s="$s█" ;;
			esac
			i=$((i + 1))
		done
		json "$s" "analyse spectrale · télémétrie" "eq"
		;;
	wired) # Liaison Wired : un pulse parcourt la ligne (Lain).
		s=''
		i=0
		p=$(( $2 % 9 ))
		while [ "$i" -lt 9 ]; do
			[ "$i" -eq "$p" ] && s="$s◉" || s="$s─"
			i=$((i + 1))
		done
		json "$s" "liaison Wired active" "wired"
		;;
	scan) # Balayage : rotation continue.
		case $(($2 % 10)) in
		0) s='⠋' ;; 1) s='⠙' ;; 2) s='⠹' ;; 3) s='⠸' ;; 4) s='⠼' ;;
		5) s='⠴' ;; 6) s='⠦' ;; 7) s='⠧' ;; 8) s='⠇' ;; *) s='⠏' ;;
		esac
		json "$s" "balayage en cours" "scan"
		;;
	*) json "?" "" "unknown" ;;
	esac
}

anim() { # anim <eq|wired|scan> [loop|once]
	i=0
	while :; do
		anim_render "$1" "$i" || exit 0
		i=$((i + 1))
		[ "${2:-loop}" = once ] && break
		sleep 0.15 || exit 0
	done
}

mode="${1:-kernel}"

case "$mode" in
brand)
	json "MIRAI" "MIRAI OS — $(uname -sr) [$(uname -i)]" "brand"
	;;
kernel)
	rel="$(uname -sr)"
	id="$(uname -i)"
	boot="$(sysctl -n kern.bootfile 2>/dev/null)"
	up="$(uptime | sed 's/^[[:space:]]*//')"
	json "KRN ${id}" "noyau ${rel} · ident ${id} · boot ${boot} · ${up}" "kernel"
	;;
be)
	be="$(bectl list -H 2>/dev/null | awk 'NR==1 {print $1}')"
	json "BE ${be:-n/a}" "environnement de démarrage actif : ${be:-n/a}" "be"
	;;
pool)
	ph="$(zpool list -H -o health 2>/dev/null | head -1)"
	pn="$(zpool list -H -o name 2>/dev/null | head -1)"
	[ -n "$ph" ] || ph="n/a"
	c="ok"
	[ "$ph" = "ONLINE" ] || c="warn"
	json "ZFS ${ph}" "pool ${pn:-n/a} : ${ph}" "$c"
	;;
mods)
	n="$(kldstat 2>/dev/null | tail -n +2 | wc -l | tr -d ' ')"
	json "MOD ${n}" "modules noyau chargés : ${n}" "mods"
	;;
net)
	# Le build waybar de FreeBSD n'expose pas de module réseau : on mesure
	# nous-mêmes la première interface non-loopback via ifconfig.
	ifn="$(ifconfig -l 2>/dev/null | tr ' ' '\n' | grep -v '^lo' | head -1)"
	ip="$(ifconfig "$ifn" 2>/dev/null | awk '/inet /{print $2; exit}')"
	if [ -n "$ip" ]; then
		json "NET ${ip}" "interface ${ifn} · ${ip}" "net"
	else
		json "NET --" "aucune adresse sur ${ifn:-aucune interface}" "net-down"
	fi
	;;
anim)
	anim "${2:-eq}" "${3:-loop}"
	;;
motd)
	o="$(printf '\033[38;5;208m')"
	c="$(printf '\033[38;5;45m')"
	d="$(printf '\033[2m')"
	r="$(printf '\033[0m')"
	printf '%s' "$o"
	printf '  ┌───────────────────────────────────────────────────────────┐\n'
	printf '  │   M I R A I   O S                                         │\n'
	printf '  │   operating system · phase 0                              │\n'
	printf '  └───────────────────────────────────────────────────────────┘\n'
	printf '%s\n' "$r"
	printf '%s  wired link established%s · noyau %s [%s]\n' "$c" "$r" "$(uname -sr)" "$(uname -i)"
	printf '%s  %s%s\n' "$d" "$(date '+%Y-%m-%d %H:%M:%S')" "$r"
	printf '\n'
	;;
*)
	json "$mode" "" "unknown"
	;;
esac
