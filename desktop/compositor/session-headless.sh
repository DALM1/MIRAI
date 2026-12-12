#!/bin/sh
#
# MIRAI — session graphique Wayland (backend headless + wayvnc)
#
# À exécuter DANS la VM FreeBSD, en root. Idempotent.
#
# Pourquoi headless : la VM n'expose ni KMS/DRM (`/dev/dri`) ni framebuffer
# (`/dev/fb0`). Le noyau ne fournit que vt(4) adossé à virtio_gpu, sans
# mode-setting ; aucun compositor Wayland à backend DRM n'est donc possible.
# La session est lancée en backend *headless* (aucun périphérique requis) avec
# le rendu logiciel **pixman**, puis exposée par **wayvnc**. L'hôte y accède via
# la redirection de port QEMU (`MIRAI_WAYVNC_PORT`, défaut 5902 -> VM 5900),
# définie dans `mirai-vm.sh`.
#
# La session tourne en root dans la VM de développement. Le poste de travail de
# production (Phase 4) s'exécutera comme utilisateur non privilégié sur un vrai
# chemin KMS/DRM ; c'est un choix de simplicité pour le banc de dev.
#
# Authentification : si un fichier de mot de passe est présent (voir
# MIRAI_VNC_PASSWORD_FILE), ce script en dérive une configuration wayvnc qui
# active l'authentification, tolère les clients VNC hérités (Partage d'écran
# macOS, crypto DES) et n'exige pas de chiffrement après authentification.
#
# Usage : sh session-headless.sh [start|stop|restart|status]
#
# Variables :
#   MIRAI_RUNTIME_DIR      XDG_RUNTIME_DIR du compositor  (défaut: /tmp/mirai-runtime)
#   MIRAI_GUI_PORT         port d'écoute de wayvnc        (défaut: 5900)
#   MIRAI_GUI_OUTPUT       nom de la sortie headless      (défaut: HEADLESS-1)
#   MIRAI_GUI_RESOLUTION   résolution demandée            (défaut: 1920x1080)
#   MIRAI_SWAY_LOG         journal de sway                (défaut: /var/log/mirai-sway.log)
#   MIRAI_WAYVNC_LOG       journal de wayvnc              (défaut: /var/log/mirai-wayvnc.log)
#   MIRAI_VNC_PASSWORD_FILE mot de passe VNC              (défaut: /usr/local/etc/mirai/vnc-password)
#   MIRAI_WAYVNC_CONFIG    configuration wayvnc générée   (défaut: /usr/local/etc/mirai/wayvnc.config)
#   MIRAI_THEME_DIR        thème du bureau (sway/waybar)  (défaut: /usr/local/etc/mirai/theme)
#   MIRAI_SWAY_CONFIG      configuration sway             (défaut: $MIRAI_THEME_DIR/sway.conf)
#   MIRAI_TZ               fuseau horaire de la session   (défaut: Asia/Shanghai)

set -eu

RUNTIME_DIR="${MIRAI_RUNTIME_DIR:-/tmp/mirai-runtime}"
GUI_PORT="${MIRAI_GUI_PORT:-5900}"
OUTPUT="${MIRAI_GUI_OUTPUT:-HEADLESS-1}"
RESOLUTION="${MIRAI_GUI_RESOLUTION:-1920x1080}"
SWAY_LOG="${MIRAI_SWAY_LOG:-/var/log/mirai-sway.log}"
WAYVNC_LOG="${MIRAI_WAYVNC_LOG:-/var/log/mirai-wayvnc.log}"
VNC_CONFIG="${MIRAI_WAYVNC_CONFIG:-/usr/local/etc/mirai/wayvnc.config}"
VNC_PASSWORD_FILE="${MIRAI_VNC_PASSWORD_FILE:-/usr/local/etc/mirai/vnc-password}"
THEME_DIR="${MIRAI_THEME_DIR:-/usr/local/etc/mirai/theme}"
SWAY_CONFIG="${MIRAI_SWAY_CONFIG:-$THEME_DIR/sway.conf}"
TZ="${MIRAI_TZ:-Asia/Shanghai}"
BIN_PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"

log() { printf '==> %s\n' "$*"; }
fail() {
	printf 'mirai-session: %s\n' "$*" >&2
	exit 1
}

[ "$(id -u)" -eq 0 ] || fail "ce script doit être exécuté en root"

sway_pid() { pgrep -x sway 2>/dev/null | head -1; }
wayvnc_pid() { pgrep -x wayvnc 2>/dev/null | head -1; }
swaysock() { ls "$RUNTIME_DIR"/sway-ipc.*.sock 2>/dev/null | head -1; }

# Dérive la configuration wayvnc du fichier de mot de passe. Renvoie 0 si une
# authentification a été configurée, 1 sinon (aucun fichier / mot de passe vide).
write_vnc_config() {
	[ -f "$VNC_PASSWORD_FILE" ] || return 1
	pw="$(sed -n 's/^[[:space:]]*password=//p' "$VNC_PASSWORD_FILE" | head -1)"
	[ -n "$pw" ] || return 1
	mkdir -p "$(dirname "$VNC_CONFIG")"
	(
		umask 077
		{
			printf 'enable_auth=true\n'
			printf 'username=\n'
			printf 'password=%s\n' "$pw"
			printf 'allow_broken_crypto=true\n'
			printf 'relax_encryption=true\n'
		} >"$VNC_CONFIG"
	)
	return 0
}

start() {
	mkdir -p "$RUNTIME_DIR"
	chmod 700 "$RUNTIME_DIR"

	# Fuseau horaire : une installation minimale ne crée pas /etc/localtime, ce
	# qui prive waybar (module clock) de toute heure locale. On le rattache au
	# fuseau demandé si l'installation ne l'a pas déjà fait.
	if [ ! -e /etc/localtime ] && [ -f "/usr/share/zoneinfo/$TZ" ]; then
		ln -sf "/usr/share/zoneinfo/$TZ" /etc/localtime
		log "fuseau horaire rattaché : $TZ"
	fi

	if [ -n "$(sway_pid)" ]; then
		log "compositor sway déjà actif (pid $(sway_pid))"
	else
		SWAY_CONF_ARG=""
		if [ -f "$SWAY_CONFIG" ]; then
			SWAY_CONF_ARG="-c $SWAY_CONFIG"
			log "démarrage de sway — thème MIRAI ($SWAY_CONFIG)"
		else
			log "démarrage de sway — configuration par défaut (thème absent)"
		fi
		# Un bus de session D-Bus est nécessaire aux clients qui en dépendent
		# (mako pour les notifications, portails). Sans systemd, il n'en existe
		# aucun par défaut : on en crée un autour de sway, qui le transmet à ses
		# enfants. Si dbus-run-session est absent, sway démarre normalement.
		SWAY_CMD="sway"
		if command -v dbus-run-session >/dev/null 2>&1; then
			SWAY_CMD="dbus-run-session -- sway"
		fi
		env -i \
			HOME=/root \
			PATH="$BIN_PATH" \
			XDG_RUNTIME_DIR="$RUNTIME_DIR" \
			XDG_SESSION_TYPE=wayland \
			XDG_CURRENT_DESKTOP=sway \
			TZ="$TZ" \
			MIRAI_THEME_DIR="$THEME_DIR" \
			WLR_BACKENDS=headless \
			WLR_RENDERER=pixman \
			WLR_LIBINPUT_NO_DEVICES=1 \
			LIBSEAT_BACKEND=noop \
			$SWAY_CMD $SWAY_CONF_ARG >"$SWAY_LOG" 2>&1 &
		i=0
		while [ -z "$(swaysock)" ] && [ "$i" -lt 50 ]; do
			sleep 0.2
			i=$((i + 1))
		done
		[ -n "$(swaysock)" ] || fail "socket Wayland absente — journal : $SWAY_LOG"
		log "compositor prêt (sortie $OUTPUT)"
	fi

	# Sortie headless : nom et résolution.
	SWAYSOCK="$(swaysock)"
	export SWAYSOCK
	swaymsg output "$OUTPUT" resolution "$RESOLUTION" >/dev/null 2>&1 || true

	# Authentification : dérive la configuration wayvnc du fichier de mot de passe.
	AUTH_ARG=""
	if write_vnc_config; then
		AUTH_ARG="-C $VNC_CONFIG"
		log "authentification VNC activée (mot de passe : $VNC_PASSWORD_FILE)"
	else
		log "aucun mot de passe VNC — session exposée SANS authentification"
	fi

	if [ -n "$(wayvnc_pid)" ]; then
		log "wayvnc déjà actif (pid $(wayvnc_pid))"
	else
		log "démarrage de wayvnc sur 0.0.0.0:$GUI_PORT"
		env -i \
			HOME=/root \
			PATH="$BIN_PATH" \
			XDG_RUNTIME_DIR="$RUNTIME_DIR" \
			WAYLAND_DISPLAY=wayland-1 \
			wayvnc $AUTH_ARG -o "$OUTPUT" 0.0.0.0 "$GUI_PORT" >"$WAYVNC_LOG" 2>&1 &
		sleep 1
		[ -n "$(wayvnc_pid)" ] || fail "wayvnc n'a pas démarré — journal : $WAYVNC_LOG"
	fi

	log "session graphique disponible sur :$GUI_PORT"
}

stop() {
	if [ -n "$(wayvnc_pid)" ]; then
		kill "$(wayvnc_pid)" 2>/dev/null || true
		log "wayvnc arrêté"
	else
		log "wayvnc déjà arrêté"
	fi
	if [ -n "$(sway_pid)" ]; then
		kill "$(sway_pid)" 2>/dev/null || true
		log "sway arrêté"
	else
		log "sway déjà arrêté"
	fi
}

status() {
	if [ -n "$(sway_pid)" ]; then
		printf '   sway    actif (pid %s)\n' "$(sway_pid)"
	else
		printf '   sway    arrêté\n'
	fi
	if [ -n "$(wayvnc_pid)" ]; then
		printf '   wayvnc  actif (pid %s)\n' "$(wayvnc_pid)"
	else
		printf '   wayvnc  arrêté\n'
	fi
	printf '   écoute  :%s\n' "$GUI_PORT"
}

case "${1:-start}" in
	start) start ;;
	stop) stop ;;
	restart)
		stop
		sleep 1
		start
		;;
	status) status ;;
	*) fail "usage : $0 [start|stop|restart|status]" ;;
esac
