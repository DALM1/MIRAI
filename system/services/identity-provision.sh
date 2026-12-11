#!/bin/sh
#
# MIRAI — identités et permissions des services natifs (ADR-0008)
#
# À exécuter DANS la VM FreeBSD, en root. Idempotent.
#
# Pose la partie système du modèle d'identités : le groupe partagé de
# l'orchestration et le répertoire des sockets de services. Les sockets
# elles-mêmes sont créées par chaque service natif à son démarrage, avec les
# droits root:<groupe> et le mode 0660 (jamais accessibles au monde).
#
# Doit rester cohérent avec `runtime/beam/lib/mirai/native/service.ex`
# (`socket_dir/0`, `service_group/0`).
#
# Usage : sh identity-provision.sh
#
# Variables :
#   MIRAI_SERVICE_GROUP  groupe partagé de l'orchestration  (défaut: mirai)
#   MIRAI_SOCKET_DIR     répertoire des sockets             (défaut: /var/run/mirai)

set -eu

GROUP="${MIRAI_SERVICE_GROUP:-mirai}"
SOCKET_DIR="${MIRAI_SOCKET_DIR:-/var/run/mirai}"

log() { printf '==> %s\n' "$*"; }
fail() {
	printf 'mirai-identity: %s\n' "$*" >&2
	exit 1
}

[ "$(id -u)" -eq 0 ] || fail "ce script doit être exécuté en root"

# --- Groupe partagé ---------------------------------------------------------
# Réunit l'orchestration (utilisateur de service non privilégié) et les sockets
# des services. Le compte administrateur de développement crée déjà ce groupe ;
# on le crée seulement s'il manque.
if pw groupshow "$GROUP" >/dev/null 2>&1; then
	log "groupe '$GROUP' présent"
else
	log "création du groupe de services '$GROUP'"
	pw groupadd "$GROUP"
fi

# --- Répertoire des sockets -------------------------------------------------
# root:<groupe>, mode 0750 : le monde ne peut ni lister ni atteindre les sockets.
log "répertoire des sockets : $SOCKET_DIR (root:$GROUP, 0750)"
install -d -o root -g "$GROUP" -m 0750 "$SOCKET_DIR"

# --- Rappel d'invariant -----------------------------------------------------
# Le modèle n'a de sens que si l'orchestration n'est pas privilégiée : une BEAM
# root contournerait la frontière que les sockets matérialisent.
log "invariant : l'orchestration (BEAM) doit tourner comme un utilisateur non privilégié,"
log "            membre du groupe '$GROUP' — jamais en root (cf. Mirai.Runtime)."

log "identités de services prêtes"
