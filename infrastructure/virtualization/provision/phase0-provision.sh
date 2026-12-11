#!/bin/sh
#
# MIRAI — socle de développement (Phase 0)
#
# À exécuter DANS la VM FreeBSD, en root, après l'installation.
# Idempotent : peut être relancé sans effet de bord destructeur.
#
# Usage : sh phase0-provision.sh
#
# Variables :
#   MIRAI_ADMIN        nom du compte administrateur   (défaut: mirai)
#   MIRAI_SSH_PUBKEY   chemin d'une clé publique SSH à installer pour l'admin
#   MIRAI_FETCH_SRC    1 pour cloner releng/15.1 dans /usr/src
#   MIRAI_SRC_BRANCH   branche des sources            (défaut: releng/15.1)

set -eu

ADMIN="${MIRAI_ADMIN:-mirai}"
SRC_BRANCH="${MIRAI_SRC_BRANCH:-releng/15.1}"

log() { printf '==> %s\n' "$*"; }
warn() { printf 'mirai-provision: ATTENTION: %s\n' "$*" >&2; }
fail() {
	printf 'mirai-provision: %s\n' "$*" >&2
	exit 1
}

[ "$(id -u)" -eq 0 ] || fail "ce script doit être exécuté en root"

version=$(freebsd-version -u 2>/dev/null || echo inconnue)
log "base détectée : FreeBSD $version"
case "$version" in
15.1*) ;;
*) warn "base attendue : 15.1-RELEASE — poursuite malgré tout" ;;
esac

# --- Paquets de développement ---------------------------------------------
log "bootstrap de pkg"
env ASSUME_ALWAYS_YES=yes pkg bootstrap -f >/dev/null 2>&1 || true

log "installation des toolchains (git, C/C++, Python, Rust, Erlang/Elixir, Go)"
pkg install -y \
	git cmake ninja pkgconf gmake ccache \
	python3 rust go erlang elixir \
	sudo tmux vim curl rsync ca_root_nss

# --- Compte administrateur -------------------------------------------------
if pw usershow "$ADMIN" >/dev/null 2>&1; then
	log "compte '$ADMIN' déjà présent"
else
	log "création du compte administrateur '$ADMIN'"
	pw useradd "$ADMIN" -m -G wheel -s /bin/sh -c "MIRAI administrator"
	chmod 750 "/home/$ADMIN"
	log "définir un mot de passe : passwd $ADMIN"
fi

if [ -n "${MIRAI_SSH_PUBKEY:-}" ]; then
	[ -f "$MIRAI_SSH_PUBKEY" ] || fail "clé publique introuvable : $MIRAI_SSH_PUBKEY"
	log "installation de la clé publique SSH pour '$ADMIN'"
	install -d -m 700 -o "$ADMIN" -g "$ADMIN" "/home/$ADMIN/.ssh"
	cat "$MIRAI_SSH_PUBKEY" >>"/home/$ADMIN/.ssh/authorized_keys"
	chmod 600 "/home/$ADMIN/.ssh/authorized_keys"
	chown "$ADMIN:$ADMIN" "/home/$ADMIN/.ssh/authorized_keys"
fi

# --- SSH -------------------------------------------------------------------
log "activation de sshd"
sysrc -f /etc/rc.conf sshd_enable=YES >/dev/null
sysrc -f /etc/rc.conf sshd_flags="-o PermitRootLogin=prohibit-password" >/dev/null
service sshd enabled >/dev/null 2>&1 || true
if service sshd status >/dev/null 2>&1; then
	log "sshd déjà actif"
else
	service sshd start || warn "sshd n'a pas démarré (vérifier /var/log/messages)"
fi

if [ -f /usr/local/etc/sudoers ]; then
	grep -q '^%wheel' /usr/local/etc/sudoers ||
		sed -i '' -e 's/^# %wheel ALL=(ALL:ALL) ALL/%wheel ALL=(ALL:ALL) ALL/' /usr/local/etc/sudoers
fi

# --- Compilation : sources et cache ---------------------------------------
log "préparation de /usr/src et du cache de compilation"
mkdir -p /usr/src /var/cache/ccache
chmod 1777 /var/cache/ccache

if ! grep -q '^WITH_CCACHE_BUILD=' /etc/make.conf 2>/dev/null; then
	cat >>/etc/make.conf <<'EOF'

# MIRAI — compilation
WITH_CCACHE_BUILD=yes
CCACHE_DIR=/var/cache/ccache
EOF
	log "WITH_CCACHE_BUILD activé dans /etc/make.conf"
fi

if [ "${MIRAI_FETCH_SRC:-0}" = "1" ]; then
	if [ -d /usr/src/.git ]; then
		log "sources déjà présentes dans /usr/src"
	else
		log "clone des sources FreeBSD $SRC_BRANCH dans /usr/src"
		git clone --depth 1 -b "$SRC_BRANCH" https://git.FreeBSD.org/src.git /usr/src
	fi
fi

# --- Environnement de boot de référence -----------------------------------
if command -v bectl >/dev/null 2>&1; then
	if bectl list >/dev/null 2>&1; then
		if bectl list | awk '{ print $1 }' | grep -qx 'clean-baseline'; then
			log "environnement de boot 'clean-baseline' déjà présent"
		else
			log "création de l'environnement de boot 'clean-baseline'"
			bectl create clean-baseline
		fi
		bectl list
	else
		warn "racine non ZFS : pas d'environnement de boot (retour arrière disque uniquement)"
	fi
else
	warn "bectl absent"
fi

# --- Crash dumps noyau -----------------------------------------------------
log "activation de la collecte des crash dumps noyau"
sysrc -f /etc/rc.conf dumpdev=AUTO >/dev/null
sysrc -f /etc/rc.conf savecore_enable=YES >/dev/null
install -d -m 700 /var/crash

# --- Poste de développement distant ---------------------------------------
# La VM n'a pas encore de session graphique : on la pilote depuis l'hôte par
# SSH (voir mirai-dev.sh). Ces réglages rendent cette voie confortable.
#
# « delamain » : concierge de la machine — permet de déléguer des commandes
# privilégiées sans mot de passe, indispensable pour scripter/automatiser.
log "sudo sans mot de passe pour le groupe wheel (développement distant)"
install -d -m 750 /usr/local/etc/sudoers.d
printf '%%wheel ALL=(ALL:ALL) NOPASSWD: ALL\n' >/usr/local/etc/sudoers.d/10-mirai-dev
chmod 440 /usr/local/etc/sudoers.d/10-mirai-dev

# Espace de travail synchronisé depuis l'hôte (« faraday » dépose le dépôt ici).
DEV_DIR="/home/$ADMIN/mirai"
log "espace de développement : $DEV_DIR"
install -d -m 755 -o "$ADMIN" -g "$ADMIN" "$DEV_DIR"

if ! grep -q 'MIRAI — environnement de développement' "/home/$ADMIN/.profile" 2>/dev/null; then
	log "profil shell de développement"
	cat >>"/home/$ADMIN/.profile" <<'EOF'

# MIRAI — environnement de développement
PATH=/usr/local/bin:/usr/local/sbin:$PATH
export PATH
alias ll='ls -lh'
alias k='kldstat'
EOF
	chown "$ADMIN:$ADMIN" "/home/$ADMIN/.profile"
fi

log "socle Phase 0 terminé"
printf '\nÉtapes suivantes :\n'
printf '  1. passwd %s\n' "$ADMIN"
printf '  2. système : reboot, puis vérifier que SSH répond sur le port 22\n'
printf '  3. hôte     : mirai-vm.sh snapshot clean-baseline\n'
