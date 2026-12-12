#!/bin/sh
#
# MIRAI - multilingual (i18n) support: fonts, locales and input method.
#
# Run inside the VM as root. Idempotent.
#
# Installs what the Wayland session needs to both *display* and *type* Latin,
# Cyrillic, Japanese and Chinese text:
#   * Noto fonts (Latin + Cyrillic via noto-basic, CJK via noto-jp / noto-sc /
#     noto-tc / noto-kr);
#   * fcitx5 with the anthy (Japanese) and chinese-addons (pinyin) engines,
#     plus the GTK3 input-module so GTK clients can talk to it;
#   * a fontconfig drop-in that builds a single Latin + Cyrillic + CJK stack;
#   * an fcitx5 profile enabling the US/RU keyboards, anthy and pinyin.
#
# The UTF-8 locales themselves (en_US, ja_JP, zh_CN, ru_RU) already ship in the
# FreeBSD base under /usr/share/locale; the session locale is selected by
# session-headless.sh (MIRAI_LANG). This script only checks they are present.
#
# Usage: sh setup-i18n.sh
#
# Variables:
#   MIRAI_I18N_DIR   directory holding this script's data files
#                    (default: the directory of this script)
#   MIRAI_FONTCONF   fontconfig drop-in installed system-wide
#                    (default: /usr/local/etc/fonts/conf.d/99-mirai.conf)
#   MIRAI_HOME       home of the session user (default: /root)
#   MIRAI_LOCALES    locales to verify                  (default: en_US ja_JP
#                                                        zh_CN ru_RU)

set -eu

SCRIPT_DIR=$(CDPATH= cd -- "$(dirname -- "$0")" && pwd)
I18N_DIR="${MIRAI_I18N_DIR:-$SCRIPT_DIR}"
FONTCONF_DEST="${MIRAI_FONTCONF:-/usr/local/etc/fonts/conf.d/99-mirai.conf}"
HOME_DIR="${MIRAI_HOME:-/root}"
FCITX_PROFILE_DIR="$HOME_DIR/.config/fcitx5"
LOCALES="${MIRAI_LOCALES:-en_US ja_JP zh_CN ru_RU}"

FONTS="noto-basic noto-jp noto-sc noto-tc noto-kr"
IME="fcitx5 fcitx5-gtk3 ja-fcitx5-anthy zh-fcitx5-chinese-addons xkeyboard-config"

log() { printf '==> %s\n' "$*"; }
err() { printf 'mirai-i18n: %s\n' "$*" >&2; exit 1; }

[ "$(id -u)" -eq 0 ] || err "exécution en root requise (installe les paquets système et les polices)"
command -v pkg >/dev/null 2>&1 || err "pkg introuvable"

# 1. Fonts. pkg install is idempotent: already-installed packages are untouched.
log "installation des polices : $FONTS"
# shellcheck disable=SC2086
pkg install -y $FONTS >&2

# 2. Input method engine.
log "installation de la méthode de saisie : $IME"
# shellcheck disable=SC2086
pkg install -y $IME >&2

# 3. fontconfig stack (Latin + Cyrillic + Japanese + Chinese).
[ -f "$I18N_DIR/fontconfig-mirai.conf" ] || err "fontconfig-mirai.conf introuvable"
log "installation de la règle fontconfig : $FONTCONF_DEST"
install -d -m 755 "$(dirname "$FONTCONF_DEST")"
install -m 644 "$I18N_DIR/fontconfig-mirai.conf" "$FONTCONF_DEST"
if command -v fc-cache >/dev/null 2>&1; then
	fc-cache -f >/dev/null 2>&1 || true
fi

# 4. fcitx5 profile (US/RU keyboards, anthy, pinyin).
[ -f "$I18N_DIR/fcitx5/profile" ] || err "fcitx5/profile introuvable"
log "installation du profil fcitx5 : $FCITX_PROFILE_DIR/profile"
install -d -m 700 "$FCITX_PROFILE_DIR"
install -m 600 "$I18N_DIR/fcitx5/profile" "$FCITX_PROFILE_DIR/profile"

# 5. Locale check (the locales ship in the base; nothing to generate).
for l in $LOCALES; do
	if [ -d "/usr/share/locale/$l.UTF-8" ]; then
		log "locale $l.UTF-8 : présente"
	else
		printf 'mirai-i18n: avertissement - locale %s.UTF-8 absente\n' "$l" >&2
	fi
done

# 6. Report what actually resolved.
if command -v fc-list >/dev/null 2>&1; then
	ja=$(fc-list :lang=ja 2>/dev/null | wc -l | tr -d ' ')
	zh=$(fc-list :lang=zh 2>/dev/null | wc -l | tr -d ' ')
	ru=$(fc-list :lang=ru 2>/dev/null | wc -l | tr -d ' ')
	log "polices résolues : $ja (ja), $zh (zh), $ru (ru)"
fi
log "support multilingue prêt"
