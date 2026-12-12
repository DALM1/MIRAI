#!/bin/sh
#
# MIRAI - graphical Wayland session (headless backend + wayvnc)
#
# Run INSIDE the FreeBSD VM, as root. Idempotent.
#
# Why headless: the VM exposes neither KMS/DRM (`/dev/dri`) nor a framebuffer
# (`/dev/fb0`). The kernel only provides vt(4) backed by virtio_gpu, without
# mode-setting; no DRM-backend Wayland compositor is therefore possible. The
# session is started on the *headless* backend (no device required) with the
# software **pixman** renderer, then exposed by **wayvnc**. The host reaches it
# through the QEMU port forward (`MIRAI_WAYVNC_PORT`, default 5902 -> VM 5900),
# defined in `mirai-vm.sh`.
#
# The session runs as root in the development VM. The production workstation
# (Phase 4) will run as an unprivileged user on a real KMS/DRM path; this is a
# simplicity choice for the dev bench.
#
# Multilingual: the session locale is a UTF-8 locale (MIRAI_LANG), so Latin,
# Cyrillic, Japanese and Chinese text all work. Locales ship in the base; the
# CJK fonts and the fcitx5 input method are installed by desktop/i18n/
# setup-i18n.sh. fcitx5 itself is started from the sway session (see sway.conf)
# so that it joins the same D-Bus session bus as the applications.
#
# Authentication: if a password file is present (see MIRAI_VNC_PASSWORD_FILE),
# this script derives a wayvnc configuration from it that enables
# authentication, tolerates legacy VNC clients (macOS Screen Sharing, DES
# crypto) and does not require encryption after authentication.
#
# Usage: sh session-headless.sh [start|stop|restart|status]
#
# Variables:
#   MIRAI_RUNTIME_DIR      compositor XDG_RUNTIME_DIR   (défaut: /tmp/mirai-runtime)
#   MIRAI_GUI_PORT         wayvnc listen port           (défaut: 5900)
#   MIRAI_GUI_OUTPUT       headless output name         (défaut: HEADLESS-1)
#   MIRAI_GUI_RESOLUTION   requested resolution         (défaut: 1920x1080)
#   MIRAI_SWAY_LOG         sway log                     (défaut: /var/log/mirai-sway.log)
#   MIRAI_WAYVNC_LOG       wayvnc log                   (défaut: /var/log/mirai-wayvnc.log)
#   MIRAI_VNC_PASSWORD_FILE VNC password                (défaut: /usr/local/etc/mirai/vnc-password)
#   MIRAI_WAYVNC_CONFIG    generated wayvnc config      (défaut: /usr/local/etc/mirai/wayvnc.config)
#   MIRAI_THEME_DIR        desktop theme (sway/waybar)  (défaut: /usr/local/etc/mirai/theme)
#   MIRAI_SWAY_CONFIG      sway configuration           (défaut: $MIRAI_THEME_DIR/sway.conf)
#   MIRAI_TZ               session time zone            (défaut: Asia/Shanghai)
#   MIRAI_LANG             session locale (UTF-8)       (défaut: en_US.UTF-8)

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
LOCALE="${MIRAI_LANG:-en_US.UTF-8}"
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

# Derive the wayvnc configuration from the password file. Returns 0 if
# authentication was configured, 1 otherwise (no file / empty password).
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

	# Time zone: a minimal install does not create /etc/localtime, which would
	# leave waybar (clock module) without any local time. Link it to the
	# requested zone if the install has not done so already.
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
		# A D-Bus session bus is required by clients that depend on it (mako
		# for notifications, portals). Without systemd there is none by
		# default: we create one around sway, which passes it on to its
		# children. If dbus-run-session is missing, sway starts normally.
		SWAY_CMD="sway"
		if command -v dbus-run-session >/dev/null 2>&1; then
			SWAY_CMD="dbus-run-session -- sway"
		fi
		# LANG/MM_CHARSET select a UTF-8 locale for the whole session (Latin,
		# Cyrillic, Japanese, Chinese). The GTK/Qt/X IM variables point clients
		# at fcitx5; sway passes its environment on to every child it execs
		# (waybar, mako, fcitx5, foot, ...).
		env -i \
			HOME=/root \
			PATH="$BIN_PATH" \
			XDG_RUNTIME_DIR="$RUNTIME_DIR" \
			XDG_SESSION_TYPE=wayland \
			XDG_CURRENT_DESKTOP=sway \
			TZ="$TZ" \
			LANG="$LOCALE" \
			MM_CHARSET=UTF-8 \
			GTK_IM_MODULE=fcitx \
			QT_IM_MODULE=fcitx \
			XMODIFIERS=@im=fcitx \
			INPUT_METHOD=fcitx \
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

	# Headless output: name and resolution.
	SWAYSOCK="$(swaysock)"
	export SWAYSOCK
	swaymsg output "$OUTPUT" resolution "$RESOLUTION" >/dev/null 2>&1 || true

	# Authentication: derive the wayvnc configuration from the password file.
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
			LANG="$LOCALE" \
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
