#!/usr/bin/env python3
"""MIRAI — générateur de la superposition animée du fond d'écran.

Produit « wallpaper.gif » : une image entièrement transparente sauf quelques
éléments strictement opaques (ligne de balayage, flots de données). Le client
`mirai-wallpaper` compose ce GIF *par-dessus* le fond fixe `wallpaper.png`.

Pourquoi des pixels seulement opaques ou pleinement transparents : le format
GIF ne connaît que la transparence binaire. En n'utilisant aucune
semi-transparence, on évite toute altération du fond fixe (pas de bandes) et
la quantification tient en une poignée de teintes. Le « halo » de la ligne de
balayage est donc rendu par paliers de couleur, non par dégradé alpha.

Usage : python3 gen-wallpaper-gif.py [sortie.gif] [largeur] [hauteur] [délai_ms]

La superposition n'a pas besoin d'être à la résolution de l'écran : le client
la recadre en « couvrir » (voir mirai-wallpaper.c). Une résolution modérée
(défaut 1280x720) suffit visuellement et divise fortement le coût de décodage
du GIF, image par image.
"""

import sys

from PIL import Image, ImageDraw

# Valeurs par défaut (surchargées par la ligne de commande).
W = 1280            # largeur de la superposition (recadrée par le client)
H = 720             # hauteur de la superposition
FRAMES = 48         # images par boucle
DELAY_MS = 100      # 100 ms -> 10 i/s, boucle d'environ 4,8 s

# Palette MIRAI (voir desktop/themes/mirai/sway.conf).
ORANGE = (255, 106, 0)
ORANGE_BRIGHT = (255, 182, 112)
ORANGE_DIM = (122, 50, 0)
ORANGE_FAINT = (70, 33, 6)
CYAN = (34, 211, 238)
CYAN_DIM = (16, 104, 124)
AMBER = (255, 158, 0)


def scanline(img, y):
    """Ligne de balayage horizontale, halo rendu par paliers opaques."""
    k = H / 1080.0
    faint = max(1, round(5 * k))
    dim = max(1, round(2 * k))
    d = ImageDraw.Draw(img)
    d.rectangle([0, y - faint, W, y + faint], fill=ORANGE_FAINT)
    d.rectangle([0, y - dim, W, y + dim], fill=ORANGE_DIM)
    d.rectangle([0, y - 1, W, y + 1], fill=ORANGE)
    d.rectangle([0, y, W, y], fill=ORANGE_BRIGHT)


def data_stream(img, f):
    """Flots de barres défilant en bas d'écran, boucle sans raccord.

    Chaque flot est une suite périodique de barres ; on décale la trame
    entière d'une période sur la durée de la boucle, ce qui rend le raccord
    invisible quelle que soit la vitesse.
    """
    d = ImageDraw.Draw(img)
    y = int(H * 0.968)
    k = W / 1920.0
    flots = (
        (CYAN, round(26 * k), max(2, round(6 * k)), round(116 * k)),
        (CYAN_DIM, round(14 * k), max(2, round(4 * k)), round(164 * k)),
        (AMBER, round(10 * k), max(2, round(3 * k)), round(208 * k)),
    )
    for color, length, thick, periode in flots:
        dx = -periode * (f / FRAMES)
        j = -1
        while True:
            x = j * periode + dx
            if x > W:
                break
            d.rectangle([x, y, x + length, y + thick], fill=color)
            j += 1


def main():
    global W, H, DELAY_MS
    out = sys.argv[1] if len(sys.argv) > 1 else "wallpaper.gif"
    if len(sys.argv) > 2:
        W = int(sys.argv[2])
    if len(sys.argv) > 3:
        H = int(sys.argv[3])
    if len(sys.argv) > 4:
        DELAY_MS = int(sys.argv[4])

    frames = []
    for f in range(FRAMES):
        img = Image.new("RGBA", (W, H), (0, 0, 0, 0))
        # Balayage : part hors écran en haut, ressort en bas (boucle nette).
        scanline(img, int(-20 + (H + 40) * (f / FRAMES)))
        data_stream(img, f)
        frames.append(img)

    frames[0].save(
        out,
        save_all=True,
        append_images=frames[1:],
        duration=DELAY_MS,
        loop=0,
        disposal=2,      # chaque image remplace la précédente (fond effacé)
        optimize=False,  # images complètes : compositing exact côté client
    )
    print(f"{out} : {FRAMES} images, {DELAY_MS} ms, {W}x{H}")


if __name__ == "__main__":
    main()
