#!/bin/sh
#
# MIRAI — compilation de la console de télémétrie (mirai-dash).
#
# À exécuter DANS la VM : le binaire est aarch64/FreeBSD et se lie aux paquets
# Qt6 installés dans la VM, pas à ceux de l'hôte. Produit /usr/local/bin/mirai-dash.
#
# Usage : sh build.sh [répertoire-destination]   (défaut : /usr/local/bin)
#
# Variables :
#   MIRAI_DASH_DIR    répertoire des sources   (défaut : /usr/local/etc/mirai/dash)
#   MIRAI_DASH_BUILD  répertoire de build      (défaut : <sources>/build)

set -eu

PATH="/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
export PATH

SRC_DIR="${MIRAI_DASH_DIR:-/usr/local/etc/mirai/dash}"
DEST="${1:-/usr/local/bin}"
BUILD_DIR="${MIRAI_DASH_BUILD:-$SRC_DIR/build}"

command -v cmake >/dev/null 2>&1 || {
	printf 'build: cmake absent (pkg install cmake)\n' >&2
	exit 1
}
command -v ninja >/dev/null 2>&1 || {
	printf 'build: ninja absent (pkg install ninja)\n' >&2
	exit 1
}

printf '==> configuration de mirai-dash\n'
cmake -S "$SRC_DIR" -B "$BUILD_DIR" -G Ninja -DCMAKE_BUILD_TYPE=Release >/dev/null

printf '==> compilation de mirai-dash\n'
cmake --build "$BUILD_DIR"

install -m 755 "$BUILD_DIR/mirai-dash" "$DEST/mirai-dash"
printf '==> installé : %s/mirai-dash\n' "$DEST"
