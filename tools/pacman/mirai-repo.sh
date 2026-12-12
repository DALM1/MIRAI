#!/bin/sh
#
# MIRAI — génération du dépôt ALPM natif
#
# Objectif : construire un dépôt ALPM consommable par pacman à partir de
# paquets FreeBSD réellement disponibles. Le script télécharge les paquets
# demandés (et, récursivement, leurs dépendances) depuis le dépôt pkg de la
# VM, résout la clôture de dépendances, traduit chaque .pkg en .pkg.tar.zst via
# pkg2alpm.py, puis publie la base du dépôt avec repo-add.
#
# Ce n'est pas un miroir du dépôt Arch : les binaires restent ceux de FreeBSD.
#
# Usage :
#   mirai-repo.sh [paquet ...]
#
#   Sans argument, une petite liste de paquets feuilles est utilisée. Les
#   paquets peuvent être donnés par nom (« figlet ») ou par origine
#   (« misc/figlet »).
#
# Variables :
#   MIRAI_REPO_DIR     répertoire du dépôt publié   (/usr/local/var/cache/mirai/repo)
#   MIRAI_PKG_CACHE    cache des .pkg téléchargés   (/usr/local/var/cache/mirai/pkgs)
#   MIRAI_REPO_NAME    nom du dépôt                 (mirai)
#   MIRAI_PKG_REPO     dépôt pkg distant interrogé  (FreeBSD-ports)
#   MIRAI_REPO_PKGS    liste par défaut des paquets
#
# Le script est idempotent : le dépôt publié est reconstruit à neuf à chaque
# exécution. Seuls les paquets de la clôture demandée (demandes + dépendances)
# sont publiés : les .pkg périmés d'exécutions précédentes, restés dans le
# cache, sont ignorés (résolution réelle des dépendances).

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
PKG2ALPM="$SCRIPT_DIR/pkg2alpm.py"

CACHE_ROOT="${MIRAI_CACHE_ROOT:-/usr/local/var/cache/mirai}"
REPO_DIR="${MIRAI_REPO_DIR:-$CACHE_ROOT/repo}"
PKG_CACHE="${MIRAI_PKG_CACHE:-$CACHE_ROOT/pkgs}"
REPO_NAME="${MIRAI_REPO_NAME:-mirai}"
REPO_PKG="${MIRAI_PKG_REPO:-FreeBSD-ports}"
PKGS_DEFAUT="${MIRAI_REPO_PKGS:-misc/figlet archivers/liblz4 shells/zsh}"

log() { printf '==> %s\n' "$*" >&2; }
err() { printf 'mirai-repo: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || err "exécution en root requise (écriture dans $CACHE_ROOT)"
command -v pkg >/dev/null 2>&1 || err "pkg (FreeBSD) introuvable"
command -v repo-add >/dev/null 2>&1 || err "repo-add introuvable (pkg install pacman)"
[ -f "$PKG2ALPM" ] || err "pkg2alpm.py introuvable : $PKG2ALPM"

pkgs="$*"
[ -n "$pkgs" ] || pkgs="$PKGS_DEFAUT"

mkdir -p "$PKG_CACHE" "$REPO_DIR"

travail=$(mktemp -d)
trap 'rm -rf "$travail"' EXIT HUP INT TERM

# 1. Téléchargement des paquets et de leurs dépendances (récursif : -d).
log "téléchargement des paquets (et dépendances) : $pkgs"
# shellcheck disable=SC2086
pkg fetch -y -d -o "$PKG_CACHE" $pkgs >&2

# 2. Clôture de dépendances.
#
# pkg fetch récupère la clôture complète, mais le cache peut aussi contenir des
# .pkg d'exécutions précédentes. On recalcule donc explicitement l'ensemble des
# paquets à publier (parcours en largeur : pkg rquery liste les dépendances
# directes, « %dn »), afin de n'émettre que les paquets réellement demandés et
# leurs dépendances.
log "résolution de la clôture de dépendances"
file="$travail/file"
vus="$travail/vus"
: > "$file"
: > "$vus"
# shellcheck disable=SC2086
for jeton in $pkgs; do
	printf '%s\n' "$jeton" >> "$file"
done
while [ -s "$file" ]; do
	item=$(head -n 1 "$file")
	tail -n +2 "$file" > "$travail/reste"
	mv "$travail/reste" "$file"
	nom=$(pkg rquery -r "$REPO_PKG" '%n' "$item" 2>/dev/null | head -n 1 || true)
	[ -n "$nom" ] || continue
	if grep -qxF "$nom" "$vus"; then
		continue
	fi
	printf '%s\n' "$nom" >> "$vus"
	deps=$(pkg rquery -r "$REPO_PKG" '%dn' "$nom" 2>/dev/null || true)
	for dep in $deps; do
		if ! grep -qxF "$dep" "$vus"; then
			printf '%s\n' "$dep" >> "$file"
		fi
	done
done
nb_cloture=$(wc -l < "$vus" | awk '{print $1}')
log "clôture : $nb_cloture paquet(s)"

# 3. Reconstruction du dépôt publié.
log "nettoyage du dépôt : $REPO_DIR"
rm -f "$REPO_DIR"/*.pkg.tar.zst
rm -f "$REPO_DIR/$REPO_NAME".db "$REPO_DIR/$REPO_NAME".files
rm -f "$REPO_DIR/$REPO_NAME".db.tar.* "$REPO_DIR/$REPO_NAME".files.tar.*

log "traduction .pkg -> .pkg.tar.zst"
n=0
for pkg in $(find "$PKG_CACHE" -type f -name '*.pkg'); do
	# Nom du paquet porté par le .pkg ; on ne convertit que la clôture.
	nom=$(pkg query -F "$pkg" '%n' 2>/dev/null || true)
	if [ -n "$nom" ] && grep -qxF "$nom" "$vus"; then
		python3 "$PKG2ALPM" "$pkg" "$REPO_DIR"
		n=$((n + 1))
	fi
done
[ "$n" -gt 0 ] || err "aucun paquet converti (clôture vide ou cache incomplet)"

# 4. Publication de la base ALPM (mirai.db.tar.zst + mirai.files.tar.zst).
#
# repo-add du port FreeBSD calcule la taille des paquets via « wc -c », dont la
# sortie est garnie d'espaces sur FreeBSD («        6 »). pacman n'analyse alors
# pas le champ %CSIZE% et refuse le téléchargement (« expected download size
# exceeded »). On interpose un « wc » qui retire cette garniture, le temps de
# l'appel à repo-add.
log "publication de la base ALPM ($n paquets)"
cat > "$travail/wc" <<'SHIM'
#!/bin/sh
# wc minimal sans garniture d'espaces (nécessaire à repo-add sous FreeBSD).
/usr/bin/wc "$@" | awk '{print $1}'
SHIM
chmod +x "$travail/wc"
PATH="$travail:$PATH" repo-add \
	"$REPO_DIR/$REPO_NAME.db.tar.zst" "$REPO_DIR"/*.pkg.tar.zst >&2

log "dépôt prêt : $REPO_DIR"
