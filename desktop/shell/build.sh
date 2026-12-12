#!/bin/sh
#
# MIRAI — compilation des composants du shell Wayland.
#
# À exécuter DANS la VM (le code est compilé pour la machine cible, pas pour
# l'hôte). Produit /usr/local/bin/mirai-wallpaper à partir du source et des
# bibliothèques présentes dans la VM (gtk3 + gtk-layer-shell + cairo).
#
# Usage : sh build.sh [répertoire-destination]   (défaut : /usr/local/bin)
#
# Variables :
#   MIRAI_SHELL_DIR  répertoire des sources   (défaut : /usr/local/etc/mirai/shell)
#   CC               compilateur              (défaut : cc)

set -eu

PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH

SRC_DIR="${MIRAI_SHELL_DIR:-/usr/local/etc/mirai/shell}"
DEST="${1:-/usr/local/bin}"
CC="${CC:-cc}"

command -v pkg-config >/dev/null 2>&1 || {
	printf 'build: pkg-config absent (pkg install pkgconf)\n' >&2
	exit 1
}
pkg-config --exists gtk+-3.0 gtk-layer-shell-0 || {
	printf 'build: bibliothèques manquantes (gtk3, gtk-layer-shell)\n' >&2
	exit 1
}

flags="$(pkg-config --cflags --libs gtk+-3.0 gtk-layer-shell-0)"

printf '==> compilation de mirai-wallpaper (%s)\n' "$CC"
$CC -O2 -Wall -Wextra -o "$DEST/mirai-wallpaper" \
	"$SRC_DIR/mirai-wallpaper.c" $flags
printf '==> installé : %s/mirai-wallpaper\n' "$DEST"
