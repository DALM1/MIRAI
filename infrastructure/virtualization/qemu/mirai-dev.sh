#!/bin/sh
#
# MIRAI — passerelle de développement (hôte -> VM)
#
# Objectif : développer sur MIRAI OS sans console graphique ni accès
# « normal ». La VM est pilotée depuis l'hôte par SSH ; cette passerelle
# automatise le va-et-vient du code et l'exécution de commandes.
#
# Usage :
#   mirai-dev.sh push [chemin]     synchronise le dépôt hôte -> VM   (« faraday »)
#   mirai-dev.sh run <commande>    exécute une commande dans la VM    (« delamain »)
#   mirai-dev.sh shell             ouvre un shell dans la VM
#   mirai-dev.sh status            état de la VM (noyau, BE, espace, dépôt)
#   mirai-dev.sh bootstrap         (re)applique le socle de dev dans la VM
#   mirai-dev.sh kernel            compile le noyau MIRAI dans la VM
#   mirai-dev.sh kernel-debug      compile le noyau MIRAI_DEBUG dans la VM
#   mirai-dev.sh diag              collecte un instantané de diagnostic kernel
#   mirai-dev.sh measure [label]   relève les mesures noyau reproductibles
#   mirai-dev.sh session-measure [label] relève les mesures de la session graphique
#   mirai-dev.sh gui               démarre la session Wayland et ouvre la session VNC
#   mirai-dev.sh i18n              installe le support multilingue (polices + méthode de saisie)
#   mirai-dev.sh dash              compile et installe la console de télémétrie Qt/QML
#
# Deux routines portent un nom emprunté à la culture populaire :
#   * « faraday »  — le transfert : pousse le dépôt de l'hôte vers la VM.
#   * « delamain » — le concierge : relaie une commande vers la machine.
#
# Variables d'environnement (alignées sur mirai-vm.sh) :
#   MIRAI_VM_DIR      ~/.mirai/vm          MIRAI_RELEASE    15.1-RELEASE
#   MIRAI_SSH_KEY_DIR ~/.mirai/ssh         MIRAI_SSH_PORT   2222
#   MIRAI_ADMIN       mirai                MIRAI_DEV_USER   mirai
#   MIRAI_DEV_DIR     /home/<admin>/mirai  MIRAI_REPO       racine du dépôt hôte
#   MIRAI_KERNCONF    MIRAI                MIRAI_DEBUGCONF  MIRAI_DEBUG
#   MIRAI_WAYVNC_PORT 5902 (session Wayland -> VM 5900)

set -eu

RELEASE="${MIRAI_RELEASE:-15.1-RELEASE}"
VM_DIR="${MIRAI_VM_DIR:-$HOME/.mirai/vm}"
ARCH="aarch64"
IMAGE_DIR="$VM_DIR/$ARCH/$RELEASE"

KEY_DIR="${MIRAI_SSH_KEY_DIR:-$HOME/.mirai/ssh}"
KEY="$KEY_DIR/id_ed25519"
SSH_PORT="${MIRAI_SSH_PORT:-2222}"
WAYVNC_PORT="${MIRAI_WAYVNC_PORT:-5902}"

ADMIN="${MIRAI_ADMIN:-mirai}"
DEV_USER="${MIRAI_DEV_USER:-$ADMIN}"
DEV_DIR="${MIRAI_DEV_DIR:-/home/$ADMIN/mirai}"
KERNCONF="${MIRAI_KERNCONF:-MIRAI}"
DEBUGCONF="${MIRAI_DEBUGCONF:-MIRAI_DEBUG}"

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO="${MIRAI_REPO:-$(CDPATH= cd -- "$SCRIPT_DIR/../../.." && pwd)}"

err() { printf 'mirai-dev: %s\n' "$*" >&2; exit 1; }
log() { printf '==> %s\n' "$*"; }

ssh_run() { # ssh_run <user> <command...>
	user="$1"
	shift
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		"$user@localhost" "$@"
}

require_key() {
	[ -f "$KEY" ] || err "clé SSH absente : $KEY (lancer : mirai-vm.sh keygen)"
}

require_vm() {
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR -o ConnectTimeout=5 \
		"$DEV_USER@localhost" true 2>/dev/null ||
		err "VM injoignable ($DEV_USER@localhost:$SSH_PORT) — la démarrer : mirai-vm.sh run"
}

# The VM has no time source of its own, so its clock drifts from the host's.
# A skewed clock also breaks the target-side builders: tar-restored files carry
# host timestamps, which then look "in the future" to ninja (it loops forever
# with "build.ninja still dirty"). Aligning the guest clock first avoids that.
sync_clock() {
	now="$(date -u +%Y%m%d%H%M.%S)"
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		root@localhost "date -u $now >/dev/null 2>&1" || true
}

# "faraday" — push the repository from the host to the VM --------------------
cmd_push() {
	require_key
	require_vm
	command -v rsync >/dev/null 2>&1 || err "rsync absent (brew install rsync)"
	src="${1:-$REPO}"
	[ -d "$src" ] || err "source introuvable : $src"
	log "faraday : $src -> $DEV_USER@localhost:$DEV_DIR"
	ssh_run "$DEV_USER" "mkdir -p '$DEV_DIR'" >/dev/null 2>&1 || true
	rsync -az --delete \
		--exclude '.git/' --exclude '.DS_Store' \
		-e "ssh -i $KEY -p $SSH_PORT -o BatchMode=yes -o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR" \
		"$src/" "$DEV_USER@localhost:$DEV_DIR/"
	log "dépôt synchronisé"
}

# "delamain" — remote execution ---------------------------------------------
cmd_run() {
	require_key
	require_vm
	[ "$#" -gt 0 ] || err "usage: mirai-dev.sh run <commande>"
	log "delamain"
	ssh_run "$DEV_USER" "$@"
}

cmd_shell() {
	require_key
	require_vm
	log "shell distant ($DEV_USER@localhost) — quitter : Ctrl-D"
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		"$DEV_USER@localhost"
}

cmd_status() {
	require_key
	require_vm
	log "état de la VM"
	ssh_run "$DEV_USER" '
		printf "   noyau    %s [%s]\n" "$(uname -srp)" "$(uname -i)"
		printf "   bootfile %s\n" "$(sysctl -n kern.bootfile)"
		printf "   BE       %s\n" "$(bectl list -H 2>/dev/null | awk "{print \$1}" | tr "\n" " ")"
		printf "   espace   %s\n" "$(df -h / | awk "NR==2 {print \$4\" libres\"}")"
		printf "   services %s\n" "$(service -e 2>/dev/null | wc -l | tr -d " ") activés"
		printf "   dépôt    %s (%s)\n" "'"$DEV_DIR"'" "$([ -d "'"$DEV_DIR"'" ] && echo présent || echo absent)"
	'
}

cmd_bootstrap() {
	require_key
	require_vm
	prov="$SCRIPT_DIR/../provision/phase0-provision.sh"
	[ -f "$prov" ] || err "script introuvable : $prov"
	log "bootstrap du socle de développement (idempotent)"
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		root@localhost 'sh -s' <"$prov"
}

# Build the MIRAI kernel directly inside the VM (requires /usr/src).
cmd_kernel() {
	require_key
	require_vm
	log "compilation du noyau $KERNCONF dans la VM (peut durer plusieurs minutes)"
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		root@localhost "cd /usr/src && make -j\$(sysctl -n hw.ncpu) buildkernel KERNCONF=$KERNCONF"
}

cmd_kernel_debug() {
	require_key
	require_vm
	log "compilation du noyau $DEBUGCONF dans la VM (instrumentation debug)"
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		root@localhost "cd /usr/src && make -j\$(sysctl -n hw.ncpu) buildkernel KERNCONF=$DEBUGCONF"
}

cmd_diag() {
	require_key
	require_vm
	log "collecte d'un instantané de diagnostic kernel"
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		root@localhost '
			set -eu
			printf "== kernel ==\n"
			printf "release   %s\n" "$(uname -srp)"
			printf "ident     %s\n" "$(uname -i)"
			printf "bootfile  %s\n" "$(sysctl -n kern.bootfile 2>/dev/null || echo inconnu)"
			printf "\n== boot environments ==\n"
			bectl list 2>/dev/null || true
			printf "\n== config compilée ==\n"
			sysctl kern.conftxt 2>/dev/null | sed -n "1,40p" || true
			printf "\n== debuggers ==\n"
			sysctl debug.kdb.available 2>/dev/null || true
			sysctl debug.kdb.current 2>/dev/null || true
			dtrace -l 2>/dev/null | sed -n "1,20p" || true
			printf "\n== modules ==\n"
			kldstat | sed -n "1,40p"
			printf "\n== mémoire / VM ==\n"
			vmstat -s | sed -n "1,25p"
			vmstat -m | sed -n "1,20p"
			printf "\n== interruptions ==\n"
			vmstat -i | sed -n "1,25p"
			printf "\n== charge ==\n"
			iostat -dx | sed -n "1,20p"
			printf "\n== derniers messages noyau ==\n"
			dmesg | tail -60
			printf "\n== crash dumps ==\n"
			sysrc -n dumpdev 2>/dev/null || true
			sysrc -n savecore_enable 2>/dev/null || true
			ls -lah /var/crash 2>/dev/null || true
		'
}

# Reproducible kernel measurements ("measure before removing").
cmd_measure() {
	require_key
	require_vm
	label="${1:-reference}"
	log "relevé de mesures du noyau ($label)"
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		root@localhost "sh '$DEV_DIR/tools/kernel-measure.sh' '$label'"
}

# Reproducible graphical-session measurements (memory footprint, CPU cost).
cmd_session_measure() {
	require_key
	require_vm
	label="${1:-reference}"
	log "relevé de mesures de la session graphique ($label)"
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		root@localhost "sh '$DEV_DIR/tools/session-measure.sh' '$label'"
}

# "i18n" — multilingual support (fonts + input method) in the VM -------------
# Pushes desktop/i18n/ into the VM and applies it as root: Noto CJK fonts,
# fcitx5 (anthy + pinyin engines) and the fontconfig stack. Idempotent.
cmd_i18n() {
	require_key
	require_vm
	i18n_dir="$REPO/desktop/i18n"
	[ -f "$i18n_dir/setup-i18n.sh" ] || err "script i18n introuvable : $i18n_dir/setup-i18n.sh"
	log "installation du support multilingue (polices + méthode de saisie)"
	tar -C "$i18n_dir" -cf - . | ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		root@localhost 'rm -rf /usr/local/etc/mirai/i18n && mkdir -p /usr/local/etc/mirai/i18n && tar -C /usr/local/etc/mirai/i18n -xf - && sh /usr/local/etc/mirai/i18n/setup-i18n.sh' | sed 's/^/    /'
}

# "dash" — telemetry console (first Qt6 / QML application) ------------------
# Pushes desktop/widgets/mirai-dash/ into the VM and builds it there: the binary
# is aarch64/FreeBSD and links against the VM's Qt6 packages, not the host's.
# Installs /usr/local/bin/mirai-dash.
cmd_dash() {
	require_key
	require_vm
	dash_dir="$REPO/desktop/widgets/mirai-dash"
	[ -f "$dash_dir/build.sh" ] || err "sources introuvables : $dash_dir/build.sh"
	sync_clock
	log "compilation de la console de télémétrie (mirai-dash)"
	tar -C "$dash_dir" -cf - . | ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		root@localhost 'rm -rf /usr/local/etc/mirai/dash && mkdir -p /usr/local/etc/mirai/dash && tar -C /usr/local/etc/mirai/dash -xf - && sh /usr/local/etc/mirai/dash/build.sh' | sed 's/^/    /'
}

# "gui" — graphical Wayland session (headless + wayvnc) ---------------------
# Pushes the VNC password (vnc-password.txt at the repository root) into the VM,
# starts the session inside the VM (idempotent), then exposes it to the host:
# through the QEMU port forward if the VM was started with it
# (MIRAI_WAYVNC_PORT), otherwise through a fallback SSH tunnel. Finally opens the
# local screen client on vnc://localhost:$WAYVNC_PORT.
cmd_gui() {
	require_key
	require_vm
	session="$REPO/desktop/compositor/session-headless.sh"
	[ -f "$session" ] || err "lanceur de session introuvable : $session"

	pw_file="$REPO/vnc-password.txt"
	if [ -f "$pw_file" ]; then
		log "installation du mot de passe VNC dans la VM"
		ssh -i "$KEY" -p "$SSH_PORT" \
			-o BatchMode=yes -o StrictHostKeyChecking=no \
			-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
			root@localhost 'install -d -m 700 /usr/local/etc/mirai && cat > /usr/local/etc/mirai/vnc-password && chmod 600 /usr/local/etc/mirai/vnc-password' <"$pw_file"
	else
		log "aucun fichier $pw_file — la session sera exposée SANS mot de passe"
	fi

	theme_dir="$REPO/desktop/themes/mirai"
	if [ -d "$theme_dir" ]; then
		log "installation du thème MIRAI dans la VM (/usr/local/etc/mirai/theme)"
		tar -C "$theme_dir" -cf - . | ssh -i "$KEY" -p "$SSH_PORT" \
			-o BatchMode=yes -o StrictHostKeyChecking=no \
			-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
			root@localhost 'rm -rf /usr/local/etc/mirai/theme && mkdir -p /usr/local/etc/mirai/theme && tar -C /usr/local/etc/mirai/theme -xf -'
	fi

	# Wayland shell components: pushed then built for the target (the binary is
	# aarch64/FreeBSD, so it is built inside the VM, not on the host).
	shell_dir="$REPO/desktop/shell"
	if [ -d "$shell_dir" ] && [ -f "$shell_dir/build.sh" ]; then
		log "compilation des composants du shell (mirai-wallpaper)"
		tar -C "$shell_dir" -cf - . | ssh -i "$KEY" -p "$SSH_PORT" \
			-o BatchMode=yes -o StrictHostKeyChecking=no \
			-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
			root@localhost 'rm -rf /usr/local/etc/mirai/shell && mkdir -p /usr/local/etc/mirai/shell && tar -C /usr/local/etc/mirai/shell -xf - && sh /usr/local/etc/mirai/shell/build.sh' | sed 's/^/    /'
	fi

	# Multilingual support: the session renders Latin/Cyrillic/CJK only once the
	# fonts and the input method are installed. Faces are read at client start,
	# so this runs before the session is (re)started below. Idempotent.
	cmd_i18n

	# Telemetry console (first Qt6 / QML application): pushed and built for the
	# target, like the shell components above.
	dash_dir="$REPO/desktop/widgets/mirai-dash"
	if [ -d "$dash_dir" ] && [ -f "$dash_dir/build.sh" ]; then
		sync_clock
		log "compilation de la console de télémétrie (mirai-dash)"
		tar -C "$dash_dir" -cf - . | ssh -i "$KEY" -p "$SSH_PORT" \
			-o BatchMode=yes -o StrictHostKeyChecking=no \
			-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
			root@localhost 'rm -rf /usr/local/etc/mirai/dash && mkdir -p /usr/local/etc/mirai/dash && tar -C /usr/local/etc/mirai/dash -xf - && sh /usr/local/etc/mirai/dash/build.sh' | sed 's/^/    /'
	fi

	log "démarrage de la session Wayland dans la VM"
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		root@localhost 'sh -s restart' <"$session" | sed 's/^/    /'

	if nc -z 127.0.0.1 "$WAYVNC_PORT" 2>/dev/null; then
		log "session déjà exposée sur localhost:$WAYVNC_PORT"
	else
		log "ouverture d'un tunnel SSH localhost:$WAYVNC_PORT -> VM:5900"
		ssh -f -N -i "$KEY" -p "$SSH_PORT" \
			-o StrictHostKeyChecking=no -o UserKnownHostsFile=/dev/null \
			-o LogLevel=ERROR -o ExitOnForwardFailure=yes \
			-L "$WAYVNC_PORT:localhost:5900" "$DEV_USER@localhost"
	fi

	if [ -f "$pw_file" ]; then
		pw="$(sed -n 's/^[[:space:]]*password=//p' "$pw_file" | head -1)"
		log "mot de passe VNC : $pw   (fichier : $pw_file)"
	fi

	url="vnc://localhost:$WAYVNC_PORT"
	if command -v open >/dev/null 2>&1; then
		log "ouverture de la session : $url"
		open "$url" 2>/dev/null || printf 'ouvrir un client VNC : %s\n' "$url"
	else
		printf 'ouvrir un client VNC : %s\n' "$url"
	fi
}

usage() {
	sed -n '2,34p' "$0" | sed 's/^# \{0,1\}//'
}

case "${1:-}" in
push) shift; cmd_push "$@" ;;
run) shift; cmd_run "$@" ;;
shell) shift; cmd_shell "$@" ;;
status) shift; cmd_status "$@" ;;
bootstrap) shift; cmd_bootstrap "$@" ;;
kernel) shift; cmd_kernel "$@" ;;
kernel-debug) shift; cmd_kernel_debug "$@" ;;
diag) shift; cmd_diag "$@" ;;
measure) shift; cmd_measure "$@" ;;
session-measure) shift; cmd_session_measure "$@" ;;
gui) shift; cmd_gui "$@" ;;
i18n) shift; cmd_i18n "$@" ;;
dash) shift; cmd_dash "$@" ;;
"" | -h | --help | help) usage ;;
*) err "commande inconnue : $1 (voir --help)" ;;
esac
