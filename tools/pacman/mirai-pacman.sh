#!/bin/sh
#
# MIRAI — point d'entrée utilisateur pour pacman
#
# Objectif : offrir une commande unique qui garantit que le dépôt ALPM MIRAI
# est à jour avant de déléguer au vrai pacman. Concrètement :
#   1. régénère le dépôt local (mirai-repo.sh) ;
#   2. installe la configuration pacman de MIRAI (/usr/local/etc/pacman.conf) ;
#   3. recharge la base de synchronisation (pacman -Sy) ;
#   4. exécute la commande demandée (pacman <args>).
#
# Usage :
#   mirai-pacman.sh                 # régénère le dépôt et recharge la base
#   mirai-pacman.sh -Ss <motif>     # recherche
#   mirai-pacman.sh -S <paquet>     # installation
#   mirai-pacman.sh -Q / -R <p>     # interrogation / suppression
#
# Variables :
#   MIRAI_PACMAN_CONF  configuration pacman à installer
#                      (défaut : pacman.conf à côté de ce script)
#   MIRAI_REPO_PKGS    liste de paquets du dépôt (transmise à mirai-repo.sh)

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
REPO_CONF="${MIRAI_PACMAN_CONF:-$SCRIPT_DIR/pacman.conf}"
PACMAN_CONF=/usr/local/etc/pacman.conf

log() { printf '==> %s\n' "$*" >&2; }
err() { printf 'mirai-pacman: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || err "exécution en root requise (pacman installe dans /usr/local/pacman)"
command -v pacman >/dev/null 2>&1 || err "pacman introuvable (pkg install pacman)"
[ -f "$REPO_CONF" ] || err "pacman.conf introuvable : $REPO_CONF"

# 1. Dépôt ALPM à jour (idempotent). mirai-repo.sh lit MIRAI_REPO_PKGS.
log "mise à jour du dépôt MIRAI"
"$SCRIPT_DIR/mirai-repo.sh"

# 2. Configuration pacman (installée si absente ou différente).
if ! cmp -s "$REPO_CONF" "$PACMAN_CONF" 2>/dev/null; then
	log "installation de la configuration pacman : $PACMAN_CONF"
	install -d -m 755 "$(dirname -- "$PACMAN_CONF")"
	install -m 644 "$REPO_CONF" "$PACMAN_CONF"
fi

# 2bis. pacman exige que GPGDir et HookDir existent, même avec SigLevel = Never.
install -d -m 700 /usr/local/etc/pacman.d/gnupg
install -d -m 755 /usr/local/etc/pacman.d/hooks

# 3. Rechargement de la base de synchronisation.
pacman -Sy --noconfirm >&2

# 4. Délégation de la commande demandée.
if [ "$#" -eq 0 ]; then
	exit 0
fi
exec pacman "$@"
