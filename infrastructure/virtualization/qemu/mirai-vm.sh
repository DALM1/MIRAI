#!/bin/sh
#
# MIRAI — VM de développement (Phase 0)
#
# Cible : FreeBSD 15.1-RELEASE / aarch64, machine virtuelle QEMU accélérée HVF.
# Aucun artefact n'est écrit dans le dépôt : tout vit dans MIRAI_VM_DIR.
#
# Usage :
#   mirai-vm.sh fetch              Télécharge et vérifie la RELEASE, décompresse l'ISO
#   mirai-vm.sh create             Crée le disque qcow2 + la NVRAM UEFI
#   mirai-vm.sh install            Démarre l'installateur FreeBSD (ISO attachée)
#   mirai-vm.sh run               Démarre la VM installée
#   mirai-vm.sh snapshot <nom>     Snapshot qcow2 (VM éteinte)
#   mirai-vm.sh snapshots          Liste les snapshots qcow2
#   mirai-vm.sh restore <nom>      Restaure un snapshot qcow2 (VM éteinte)
#   mirai-vm.sh info               Affiche chemins, état et réglages
#   mirai-vm.sh destroy            Supprime disque et NVRAM (confirmation requise)
#
#   mirai-vm.sh keygen             Génère la paire de clés SSH de développement
#   mirai-vm.sh iso                Construit l'ISO d'installation automatisée
#   mirai-vm.sh autoinstall        Enchaîne iso + installation sans écran +
#                                  provisioning + snapshot 'clean-baseline'
#
# Variables d'environnement :
#   MIRAI_VM_DIR     ~/.mirai/vm        MIRAI_MEM        8G
#   MIRAI_RELEASE    15.1-RELEASE       MIRAI_CPUS       6
#   MIRAI_DISK_SIZE  80G                MIRAI_GIC        2
#   MIRAI_VNC        0  (-> 5900)       MIRAI_SSH_PORT   2222
#   MIRAI_WAYVNC_PORT 5902 (session Wayland -> VM 5900)
#   MIRAI_SSH_KEY_DIR ~/.mirai/ssh      MIRAI_HOSTNAME   mirai-dev
#   MIRAI_COMPONENTS base src           MIRAI_ADMIN      mirai
#   MIRAI_ROOT_PASSWORD (aléatoire)     MIRAI_INSTALL_WAIT 2400
#   MIRAI_SSH_WAIT   600
#
# Note : MIRAI_GIC=2 est le défaut le plus compatible avec HVF. Passer à 3 si besoin
#        de plus de 8 vCPU (vérifier le support HVF/GICv3 sur la machine hôte).

set -eu

RELEASE="${MIRAI_RELEASE:-15.1-RELEASE}"
VERSION="${RELEASE%-RELEASE}"
VM_DIR="${MIRAI_VM_DIR:-$HOME/.mirai/vm}"
MEM="${MIRAI_MEM:-8G}"
CPUS="${MIRAI_CPUS:-6}"
DISK_SIZE="${MIRAI_DISK_SIZE:-80G}"
GIC="${MIRAI_GIC:-2}"
VNC_DISPLAY="${MIRAI_VNC:-0}"
SSH_PORT="${MIRAI_SSH_PORT:-2222}"
VNC_PORT=$((5900 + VNC_DISPLAY))
# Session graphique Wayland : le compositor headless expose la session via
# wayvnc (port 5900 dans la VM), redirigé ici vers l'hôte. La console série/vt
# de QEMU reste sur VNC_PORT ; 5900 est réservé par le partage d'écran macOS.
WAYVNC_PORT="${MIRAI_WAYVNC_PORT:-5902}"

ARCH="aarch64"
MACH="arm64"
BASE_URL="https://download.freebsd.org/releases/$MACH/$ARCH/ISO-IMAGES/$VERSION"

IMAGE_DIR="$VM_DIR/$ARCH/$RELEASE"
DISK="$IMAGE_DIR/mirai-dev.qcow2"
VARS="$IMAGE_DIR/efi-vars.fd"
ISO_NAME="FreeBSD-$RELEASE-$MACH-$ARCH-disc1.iso"
ISO="$IMAGE_DIR/$ISO_NAME"

# Identifiant de volume ISO9660 ; doit correspondre à /etc/fstab du média
# (le noyau monte la racine via cd9660:/dev/iso9660/<volid>).
VOLID="$(printf '%s' "$VERSION" | tr '.' '_' | tr '[:lower:]' '[:upper:]')_RELEASE_$(printf '%s' "$ARCH" | tr '[:lower:]' '[:upper:]')_CD"

# --- Composants de l'installation automatisée -----------------------------
SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
MEDIA_DIR="$SCRIPT_DIR/media"
BUILD_DIR="$IMAGE_DIR/build"
AUTOISO="$IMAGE_DIR/mirai-$VERSION-$ARCH-autoinstall.iso"
INSTALL_LOG="$IMAGE_DIR/autoinstall.log"
BOOT_LOG="$IMAGE_DIR/boot.log"

KEY_DIR="${MIRAI_SSH_KEY_DIR:-$HOME/.mirai/ssh}"
KEY="$KEY_DIR/id_ed25519"

MIRAI_HOSTNAME="${MIRAI_HOSTNAME:-mirai-dev}"
MIRAI_ADMIN="${MIRAI_ADMIN:-mirai}"
MIRAI_COMPONENTS="${MIRAI_COMPONENTS:-base src}"
MIRAI_ROOT_PASSWORD="${MIRAI_ROOT_PASSWORD:-}"
INSTALL_WAIT="${MIRAI_INSTALL_WAIT:-2400}"
SSH_WAIT="${MIRAI_SSH_WAIT:-600}"

PROVISION_SCRIPT="$SCRIPT_DIR/../provision/phase0-provision.sh"

FW_CODE="${MIRAI_FW_CODE:-/opt/homebrew/share/qemu/edk2-aarch64-code.fd}"

err() { printf 'mirai-vm: %s\n' "$*" >&2; exit 1; }
log() { printf '==> %s\n' "$*"; }
warn() { printf 'mirai-vm: ATTENTION: %s\n' "$*" >&2; }

require_tools() {
	command -v qemu-system-aarch64 >/dev/null 2>&1 || err "qemu-system-aarch64 absent (brew install qemu)"
	command -v qemu-img >/dev/null 2>&1 || err "qemu-img absent (brew install qemu)"
}

require_firmware() {
	[ -f "$FW_CODE" ] || err "firmware UEFI absent: $FW_CODE (brew install qemu)"
}

require_disk() {
	[ -f "$DISK" ] || err "disque absent: $DISK — lancer 'create' d'abord"
	[ -f "$VARS" ] || err "NVRAM UEFI absente: $VARS — lancer 'create' d'abord"
}

# Invocation QEMU commune ; les arguments supplémentaires sont ajoutés par l'appelant.
run_qemu() {
	qemu-system-aarch64 \
		-name "mirai-$RELEASE-$ARCH" \
		-machine "virt,gic-version=$GIC,highmem=on" \
		-accel hvf \
		-cpu host \
		-smp "$CPUS" \
		-m "$MEM" \
		-drive "if=pflash,format=raw,readonly=on,file=$FW_CODE" \
		-drive "if=pflash,format=raw,file=$VARS" \
		-device virtio-gpu-pci \
		-device qemu-xhci \
		-device usb-kbd \
		-device usb-tablet \
		-device virtio-rng-pci \
		-netdev "user,id=net0,hostfwd=tcp::${SSH_PORT}-:22,hostfwd=tcp::${WAYVNC_PORT}-:5900" \
		-device "virtio-net-pci,netdev=net0" \
		-vnc ":$VNC_DISPLAY" \
		"$@"
}

cmd_fetch() {
	require_tools
	mkdir -p "$IMAGE_DIR"

	if [ -f "$ISO" ]; then
		log "ISO déjà présente : $ISO"
		return 0
	fi

	log "téléchargement de FreeBSD $RELEASE ($ARCH) — ISO $VERSION"
	curl -fL --retry 3 --progress-bar -o "$ISO.xz" "$BASE_URL/$ISO_NAME.xz"

	log "récupération des sommes de contrôle signées"
	curl -fL --retry 3 -o "$IMAGE_DIR/CHECKSUM.SHA256" \
		"$BASE_URL/CHECKSUM.SHA256-FreeBSD-$RELEASE-$MACH-$ARCH"

	log "vérification SHA256"
	expected=$(awk -v f="$(basename "$ISO.xz")" 'index($0, "(" f ")") > 0 { print $NF }' \
		"$IMAGE_DIR/CHECKSUM.SHA256")
	[ -n "$expected" ] || err "somme de contrôle introuvable pour $(basename "$ISO.xz")"
	actual=$(shasum -a 256 "$ISO.xz" | awk '{ print $1 }')
	[ "$expected" = "$actual" ] || err "somme SHA256 invalide pour $(basename "$ISO.xz")"
	log "somme SHA256 valide"

	log "décompression"
	unxz -f "$ISO.xz"
	log "ISO prête : $ISO"
}

cmd_create() {
	require_tools
	require_firmware
	mkdir -p "$IMAGE_DIR"

	if [ -f "$DISK" ]; then
		log "disque déjà présent : $DISK"
	else
		log "création du disque qcow2 ($DISK_SIZE)"
		qemu-img create -f qcow2 "$DISK" "$DISK_SIZE" >/dev/null
	fi

	if [ -f "$VARS" ]; then
		log "NVRAM UEFI déjà présente : $VARS"
	else
		log "création de la NVRAM UEFI (64 Mio, initialisée par le firmware)"
		qemu-img create -f raw "$VARS" 64m >/dev/null
	fi

	log "prêt. Étape suivante : 'install' (console VNC : vnc://localhost:$VNC_PORT)"
}

cmd_install() {
	require_tools
	require_firmware
	require_disk
	[ -f "$ISO" ] || err "ISO absente: $ISO — lancer 'fetch' d'abord"

	log "démarrage de l'installateur FreeBSD $RELEASE"
	log "console graphique : vnc://localhost:$VNC_PORT"
	log "recommandation : ZFS racine, UEFI, hostname 'mirai-dev'"
	run_qemu \
		-drive "if=none,id=hd0,file=$DISK,format=qcow2" \
		-device "virtio-blk-pci,drive=hd0" \
		-device virtio-scsi-pci,id=scsi0 \
		-drive "if=none,id=cd0,file=$ISO,media=cdrom,readonly=on" \
		-device "scsi-cd,bus=scsi0.0,drive=cd0" \
		-boot "order=d,menu=on"
}

cmd_run() {
	require_tools
	require_firmware
	require_disk

	log "démarrage de la VM installée"
	log "console VNC : vnc://localhost:$VNC_PORT"
	log "SSH : ssh -p $SSH_PORT mirai@localhost"
	run_qemu \
		-drive "if=none,id=hd0,file=$DISK,format=qcow2" \
		-device "virtio-blk-pci,drive=hd0"
}

cmd_snapshot() {
	require_tools
	require_disk
	name="${1:-}"
	[ -n "$name" ] || err "usage: mirai-vm.sh snapshot <nom>"
	log "snapshot qcow2 '$name'"
	qemu-img snapshot -c "$name" "$DISK"
	qemu-img snapshot -l "$DISK"
}

cmd_snapshots() {
	require_tools
	require_disk
	qemu-img snapshot -l "$DISK"
}

cmd_restore() {
	require_tools
	require_disk
	name="${1:-}"
	[ -n "$name" ] || err "usage: mirai-vm.sh restore <nom>"
	log "restauration du snapshot qcow2 '$name' (la VM doit être éteinte)"
	qemu-img snapshot -a "$name" "$DISK"
	qemu-img snapshot -l "$DISK"
}

cmd_info() {
	log "réglages"
	printf '   RELEASE       %s\n' "$RELEASE"
	printf '   ARCH          %s\n' "$ARCH"
	printf '   VM_DIR        %s\n' "$IMAGE_DIR"
	printf '   DISQUE        %s\n' "$DISK"
	printf '   NVRAM         %s\n' "$VARS"
	printf '   ISO           %s\n' "$ISO"
	printf '   MEM / CPU     %s / %s\n' "$MEM" "$CPUS"
	printf '   VNC / SSH     %s / %s\n' "$VNC_PORT" "$SSH_PORT"
	printf '   firmware      %s\n' "$FW_CODE"
	printf '   RELEASE env   %s\n' "${MIRAI_RELEASE:-défaut}"
	if [ -f "$DISK" ]; then
		printf '   état          disque présent (%s alloués)\n' "$(du -h "$DISK" | awk '{ print $1 }')"
	else
		printf '   état          aucun disque (lancer create)\n'
	fi
}

cmd_destroy() {
	require_tools
	log "suppression de $DISK et $VARS"
	printf 'Confirmer la suppression des artefacts de VM ? [oui/non] '
	read -r answer || answer=""
	case "$answer" in
	oui | OUI | Oui | y | Y)
		rm -f "$DISK" "$VARS"
		log "artefacts supprimés (l'ISO est conservée)"
		;;
	*)
		log "annulé"
		;;
	esac
}

# ---------------------------------------------------------------------------
# Installation automatisée (console série, sans écran)
# ---------------------------------------------------------------------------

# Invocation QEMU sans affichage ; le premier argument est le fichier de
# journal de la console série, les suivants sont ajoutés à la ligne QEMU.
run_qemu_headless() {
	serialf="$1"
	shift
	qemu-system-aarch64 \
		-name "mirai-$RELEASE-$ARCH" \
		-machine "virt,gic-version=$GIC,highmem=on" \
		-accel hvf \
		-cpu host \
		-smp "$CPUS" \
		-m "$MEM" \
		-drive "if=pflash,format=raw,readonly=on,file=$FW_CODE" \
		-drive "if=pflash,format=raw,file=$VARS" \
		-device virtio-gpu-pci \
		-device virtio-rng-pci \
		-netdev "user,id=net0,hostfwd=tcp::${SSH_PORT}-:22" \
		-device "virtio-net-pci,netdev=net0" \
		-display none \
		-serial "file:$serialf" \
		"$@"
}

ssh_root() {
	ssh -i "$KEY" -p "$SSH_PORT" \
		-o BatchMode=yes -o StrictHostKeyChecking=no \
		-o UserKnownHostsFile=/dev/null -o LogLevel=ERROR \
		-o ConnectTimeout=5 "root@localhost" "$@"
}

wait_for_ssh() {
	deadline=$(( $(date +%s) + SSH_WAIT ))
	while [ "$(date +%s)" -lt "$deadline" ]; do
		if ssh_root true >/dev/null 2>&1; then
			return 0
		fi
		sleep 5
	done
	return 1
}

cmd_keygen() {
	mkdir -p "$KEY_DIR"
	chmod 700 "$KEY_DIR"
	if [ -f "$KEY" ]; then
		log "clé SSH déjà présente : $KEY"
	else
		log "génération de la clé SSH de développement"
		ssh-keygen -t ed25519 -N '' -C "mirai-dev" -f "$KEY" >/dev/null
		chmod 600 "$KEY"
	fi
}

cmd_iso() {
	require_tools
	command -v xorriso >/dev/null 2>&1 || err "xorriso absent (brew install xorriso)"
	[ -f "$ISO" ] || err "ISO d'origine absente: $ISO — lancer 'fetch' d'abord"
	[ -f "$MEDIA_DIR/installerconfig.in" ] || err "modèle absent: $MEDIA_DIR/installerconfig.in"
	[ -f "$KEY" ] || err "clé SSH absente: $KEY — lancer 'keygen' d'abord"

	rootpw="$MIRAI_ROOT_PASSWORD"
	if [ -z "$rootpw" ]; then
		rootpw=$(openssl rand -hex 12)
	fi

	log "extraction de l'arbre du média"
	rm -rf "$BUILD_DIR/tree"
	mkdir -p "$BUILD_DIR/tree"
	xorriso -osirrox on:auto_chmod_on -indev "$ISO" -extract / "$BUILD_DIR/tree" >/dev/null 2>&1 ||
		err "échec de l'extraction de l'ISO"
	chmod -R u+rwX "$BUILD_DIR/tree" 2>/dev/null || true

	log "extraction de l'image EFI de démarrage"
	mkdir -p "$BUILD_DIR/bootimg"
	xorriso -indev "$ISO" -osirrox on -extract_boot_images "$BUILD_DIR/bootimg" >/dev/null 2>&1 || true
	[ -f "$BUILD_DIR/bootimg/eltorito_img1_uefi.img" ] || err "image EFI El Torito introuvable dans l'ISO"

	log "injection de /etc/installerconfig"
	PUB="$(cat "$KEY.pub")" \
	HN="$MIRAI_HOSTNAME" AD="$MIRAI_ADMIN" RP="$rootpw" CP="$MIRAI_COMPONENTS" \
	perl -pe 's/\@MIRAI_SSH_PUBKEY\@/$ENV{PUB}/g;
	          s/\@MIRAI_HOSTNAME\@/$ENV{HN}/g;
	          s/\@MIRAI_ADMIN\@/$ENV{AD}/g;
	          s/\@MIRAI_ROOT_PASSWORD\@/$ENV{RP}/g;
	          s/\@MIRAI_COMPONENTS\@/$ENV{CP}/g' \
		"$MEDIA_DIR/installerconfig.in" > "$BUILD_DIR/tree/etc/installerconfig"
	chmod 644 "$BUILD_DIR/tree/etc/installerconfig"

	log "mise en place du loader.conf média (console série)"
	install -m 644 "$MEDIA_DIR/loader.conf" "$BUILD_DIR/tree/boot/loader.conf"

	# Sur console série, startbsdinstall affiche « Console type [vt100]: » et
	# bloque sur `read TERM` : on neutralise cette lecture pour que
	# l'installation se déroule sans aucune interaction.
	log "neutralisation de l'invite « Console type » (installation non-interactive)"
	startbsdinstall="$BUILD_DIR/tree/usr/libexec/bsdinstall/startbsdinstall"
	if grep -q 'read TERM' "$startbsdinstall"; then
		sed -i '' -e 's/read TERM/# MIRAI: invite console neutralisée/' "$startbsdinstall"
	fi
	if grep -q '^[[:space:]]*read TERM' "$startbsdinstall"; then
		err "échec de la neutralisation de startbsdinstall"
	fi

	log "correspondance du volume ISO : $VOLID"
	sed -i '' -e "s|/dev/iso9660/[^[:space:]]*|/dev/iso9660/$VOLID|" "$BUILD_DIR/tree/etc/fstab"

	cp "$BUILD_DIR/bootimg/eltorito_img1_uefi.img" "$BUILD_DIR/tree/boot/efi.img"

	log "construction de l'ISO d'installation automatisée"
	xorriso -as mkisofs -iso-level 3 -R -full-iso9660-filenames \
		-V "$VOLID" \
		-e boot/efi.img -no-emul-boot -isohybrid-gpt-basdat \
		-o "$AUTOISO" "$BUILD_DIR/tree" >/dev/null 2>&1 ||
		err "échec de la construction de l'ISO"

	printf '%s\n' "$rootpw" > "$IMAGE_DIR/root-password.txt"
	chmod 600 "$IMAGE_DIR/root-password.txt"
	log "ISO prête : $AUTOISO"
	log "mot de passe root consigné dans : $IMAGE_DIR/root-password.txt"
}

cmd_autoinstall() {
	require_tools
	require_firmware
	cmd_keygen
	cmd_iso

	# Repartir d'un état vierge : un pool ZFS résiduel (issu d'une
	# installation précédente) ferait basculer zfsboot en dialogue
	# interactif « zroot is already taken » et bloquerait la construction.
	# Une NVRAM UEFI résiduelle, elle, accumule des entrées de démarrage
	# parasites qui empêchent le firmware de démarrer le média.
	log "réinitialisation de l'état de la VM (disque + NVRAM UEFI)"
	rm -f "$DISK" "$VARS"
	cmd_create

	log "=== phase 1/3 : installation sans écran (journal: $INSTALL_LOG) ==="
	: > "$INSTALL_LOG"
	run_qemu_headless "$INSTALL_LOG" -no-reboot \
		-drive "if=none,id=hd0,file=$DISK,format=qcow2" \
		-device "virtio-blk-pci,drive=hd0" \
		-device virtio-scsi-pci,id=scsi0 \
		-drive "if=none,id=cd0,file=$AUTOISO,media=cdrom,readonly=on" \
		-device "scsi-cd,bus=scsi0.0,drive=cd0" \
		-boot "order=d,menu=on" &
	qpid=$!
	deadline=$(( $(date +%s) + INSTALL_WAIT ))
	installed=0
	while kill -0 "$qpid" 2>/dev/null; do
		if grep -q 'MIRAI-INSTALL-COMPLETE' "$INSTALL_LOG" 2>/dev/null; then
			installed=1
			# Laisser bsdinstall finaliser (entropy, umount, export du pool)
			# puis redémarrer la machine.
			sleep 20
			break
		fi
		if [ "$(date +%s)" -ge "$deadline" ]; then
			break
		fi
		sleep 5
	done
	kill "$qpid" 2>/dev/null || true
	wait "$qpid" 2>/dev/null || true
	[ "$installed" -eq 1 ] ||
		err "l'installation n'a pas abouti — voir $INSTALL_LOG"
	log "installation terminée"

	log "=== phase 2/3 : démarrage + provisioning (journal: $BOOT_LOG) ==="
	: > "$BOOT_LOG"
	run_qemu_headless "$BOOT_LOG" \
		-drive "if=none,id=hd0,file=$DISK,format=qcow2" \
		-device "virtio-blk-pci,drive=hd0" &
	qpid=$!
	trap 'kill "$qpid" 2>/dev/null || true' EXIT

	if wait_for_ssh; then
		log "SSH disponible — exécution de phase0-provision.sh"
		ssh_root 'sh -s' < "$PROVISION_SCRIPT"
	else
		err "SSH injoignable — voir $BOOT_LOG"
	fi

	log "=== phase 3/3 : arrêt propre + snapshot ==="
	ssh_root 'sync; shutdown -p now' >/dev/null 2>&1 || true
	i=0
	while kill -0 "$qpid" 2>/dev/null && [ "$i" -lt 60 ]; do
		sleep 2
		i=$(( i + 1 ))
	done
	kill "$qpid" 2>/dev/null || true
	wait "$qpid" 2>/dev/null || true
	trap - EXIT

	cmd_snapshot clean-baseline
	log "socle prêt : snapshot 'clean-baseline'"
	printf '\nÉtapes suivantes :\n'
	printf '  démarrer la VM : mirai-vm.sh run   (VNC vnc://localhost:%s)\n' "$VNC_PORT"
	printf '  SSH            : ssh -i %s -p %s %s@localhost\n' "$KEY" "$SSH_PORT" "$MIRAI_ADMIN"
}

usage() {
	sed -n '2,33p' "$0" | sed 's/^# \{0,1\}//'
}

case "${1:-}" in
fetch) shift; cmd_fetch "$@" ;;
create) shift; cmd_create "$@" ;;
install) shift; cmd_install "$@" ;;
run) shift; cmd_run "$@" ;;
snapshot) shift; cmd_snapshot "$@" ;;
snapshots) shift; cmd_snapshots "$@" ;;
restore) shift; cmd_restore "$@" ;;
info) shift; cmd_info "$@" ;;
destroy) shift; cmd_destroy "$@" ;;
keygen) shift; cmd_keygen "$@" ;;
iso) shift; cmd_iso "$@" ;;
autoinstall) shift; cmd_autoinstall "$@" ;;
"" | -h | --help | help) usage ;;
*) err "commande inconnue: $1 (voir --help)" ;;
esac
