/*
 * MIRAI — fond d'écran animé (client Wayland natif).
 *
 * Une image fixe (wallpaper.png) est dessinée en premier, puis un GIF animé
 * (wallpaper.gif) est composé par-dessus en boucle : c'est ce qui donne au
 * bureau son « pouls » (ligne de balayage, flots de données) sans jamais
 * masquer le fond.
 *
 * Pourquoi un client maison plutôt qu'un outil existant : le rendu de la
 * session est logiciel (backend headless + pixman), sans GL/EGL effectif ; les
 * poseurs de fond usuels (swaybg, swww, mpvpaper) ne savent pas jouer un GIF,
 * ou exigent une accélération absente. gtk-layer-shell, lui, est présent et
 * suffit : la fenêtre est posée sur la couche « background », ancrée aux
 * quatre bords, et ne demande jamais le clavier.
 *
 * Usage : mirai-wallpaper [-b fond.png] [-a superposition.gif]
 *   -b, --base       image fixe dessinée en premier (cadrage « couvrir »)
 *   -a, --animation  GIF animé superposé, joué en boucle
 *
 * Une fenêtre est créée par sortie (écran).
 */

#include <gtk/gtk.h>
#include <gtk-layer-shell/gtk-layer-shell.h>
#include <cairo.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

/* L'API d'animation de gdk-pixbuf (GdkPixbufAnimation) est marquée dépréciée
   depuis 2.44, sans remplacement exploitable depuis GTK3 : c'est le seul
   lecteur de GIF animé disponible ici. L'avertissement est donc neutralisé
   pour ce fichier uniquement, plutôt que globalement dans la compilation. */
#pragma GCC diagnostic ignored "-Wdeprecated-declarations"

typedef struct {
	GtkWidget *win;
	GdkPixbuf *base;                /* image fixe (partagée) */
	GdkPixbufAnimation *anim;       /* superposition animée (partagée) */
	GdkPixbufAnimationIter *iter;   /* itérateur propre à cette fenêtre */
	cairo_surface_t *base_surf;     /* fond fixe pré-composé (cache) */
	int base_w, base_h;             /* taille pour laquelle il est valide */
} MiraiWall;

/* Dessine une image en « couvrir » : elle remplit la zone sans déformation,
   quitte à déborder, et reste centrée. */
static void draw_cover(cairo_t *cr, GdkPixbuf *pb, int width, int height) {
	int iw = gdk_pixbuf_get_width(pb);
	int ih = gdk_pixbuf_get_height(pb);
	if (iw <= 0 || ih <= 0)
		return;
	double sw = (double)width / iw;
	double sh = (double)height / ih;
	double s = sw > sh ? sw : sh;
	cairo_save(cr);
	cairo_translate(cr, (width - iw * s) / 2.0, (height - ih * s) / 2.0);
	cairo_scale(cr, s, s);
	gdk_cairo_set_source_pixbuf(cr, pb, 0, 0);
	cairo_pattern_set_filter(cairo_get_source(cr), CAIRO_FILTER_BILINEAR);
	cairo_paint(cr);
	cairo_restore(cr);
}

static gboolean on_draw(GtkWidget *w, cairo_t *cr, gpointer data) {
	MiraiWall *m = data;
	GtkAllocation a;
	gtk_widget_get_allocation(w, &a);

	/* Le fond ne change jamais : on le compose une seule fois dans une
	   surface, puis on ne fait plus que la recopier à chaque image. */
	if (!m->base_surf || m->base_w != a.width || m->base_h != a.height) {
		if (m->base_surf)
			cairo_surface_destroy(m->base_surf);
		m->base_surf = cairo_image_surface_create(CAIRO_FORMAT_RGB24,
		                                          a.width, a.height);
		m->base_w = a.width;
		m->base_h = a.height;
		cairo_t *bc = cairo_create(m->base_surf);
		cairo_set_source_rgb(bc, 0.024, 0.027, 0.039);   /* #06070A */
		cairo_paint(bc);
		if (m->base)
			draw_cover(bc, m->base, a.width, a.height);
		cairo_destroy(bc);
	}
	cairo_set_source_surface(cr, m->base_surf, 0, 0);
	cairo_paint(cr);

	if (m->anim)
		draw_cover(cr, gdk_pixbuf_animation_iter_get_pixbuf(m->iter),
		           a.width, a.height);
	return FALSE;
}

/* Avance d'une image puis reprogramme le prochain réveil sur le délai réel de
   la trame (les GIF peuvent avoir des délais variables). */
static gboolean advance_cb(gpointer data) {
	MiraiWall *m = data;
	int delay = 100;
	if (m->anim) {
		gdk_pixbuf_animation_iter_advance(m->iter, NULL);
		delay = gdk_pixbuf_animation_iter_get_delay_time(m->iter);
		if (delay < 20)
			delay = 100;
		gtk_widget_queue_draw(m->win);
	}
	g_timeout_add(delay, advance_cb, m);
	return G_SOURCE_REMOVE;
}

static void make_window(GdkMonitor *monitor, GdkPixbuf *base,
                        GdkPixbufAnimation *anim) {
	MiraiWall *m = g_new0(MiraiWall, 1);
	m->base = base;
	m->anim = anim;
	if (anim)
		m->iter = gdk_pixbuf_animation_get_iter(anim, NULL);

	GtkWidget *win = gtk_window_new(GTK_WINDOW_TOPLEVEL);
	m->win = win;
	gtk_widget_set_app_paintable(win, TRUE);

	gtk_layer_init_for_window(GTK_WINDOW(win));
	if (monitor)
		gtk_layer_set_monitor(GTK_WINDOW(win), monitor);
	gtk_layer_set_layer(GTK_WINDOW(win), GTK_LAYER_SHELL_LAYER_BACKGROUND);
	gtk_layer_set_anchor(GTK_WINDOW(win), GTK_LAYER_SHELL_EDGE_TOP, TRUE);
	gtk_layer_set_anchor(GTK_WINDOW(win), GTK_LAYER_SHELL_EDGE_BOTTOM, TRUE);
	gtk_layer_set_anchor(GTK_WINDOW(win), GTK_LAYER_SHELL_EDGE_LEFT, TRUE);
	gtk_layer_set_anchor(GTK_WINDOW(win), GTK_LAYER_SHELL_EDGE_RIGHT, TRUE);
	gtk_layer_set_exclusive_zone(GTK_WINDOW(win), -1);
	/* Le fond ne doit jamais intercepter clic ni frappe : l'interface reste
	   parfaitement utilisable par-dessus. */
	gtk_layer_set_keyboard_mode(GTK_WINDOW(win),
	                            GTK_LAYER_SHELL_KEYBOARD_MODE_NONE);
	gtk_layer_set_namespace(GTK_WINDOW(win), "mirai-wallpaper");

	/* connect_after : dessiner APRÈS le gestionnaire par défaut, sinon le fond
	   de thème de GtkWindow recouvre notre propre dessin. */
	g_signal_connect_after(win, "draw", G_CALLBACK(on_draw), m);
	gtk_widget_show_all(win);

	if (anim && !gdk_pixbuf_animation_is_static_image(anim)) {
		int delay = gdk_pixbuf_animation_iter_get_delay_time(m->iter);
		if (delay < 20)
			delay = 100;
		g_timeout_add(delay, advance_cb, m);
	}
}

static void usage(const char *p) {
	fprintf(stderr,
	        "usage : %s [-b fond.png] [-a superposition.gif]\n"
	        "  -b, --base       image fixe dessinée en premier (cadrage « couvrir »)\n"
	        "  -a, --animation  GIF animé superposé, joué en boucle\n",
	        p);
}

int main(int argc, char **argv) {
	const char *base_path = NULL;
	const char *anim_path = NULL;

	for (int i = 1; i < argc; i++) {
		if ((!strcmp(argv[i], "-b") || !strcmp(argv[i], "--base")) && i + 1 < argc)
			base_path = argv[++i];
		else if ((!strcmp(argv[i], "-a") || !strcmp(argv[i], "--animation")) && i + 1 < argc)
			anim_path = argv[++i];
		else if (!strcmp(argv[i], "-h") || !strcmp(argv[i], "--help")) {
			usage(argv[0]);
			return 0;
		} else {
			fprintf(stderr, "mirai-wallpaper : argument inconnu : %s\n", argv[i]);
			usage(argv[0]);
			return 2;
		}
	}
	if (!base_path && !anim_path) {
		usage(argv[0]);
		return 2;
	}

	/* NULL, NULL : ne pas laisser GTK interpréter nos propres options. */
	gtk_init(NULL, NULL);

	/* Aucun fond de thème : la fenêtre doit être transparente jusqu'à notre
	   premier dessin, sinon un rectangle clair clignote au démarrage. */
	GtkCssProvider *css = gtk_css_provider_new();
	gtk_css_provider_load_from_data(css, "window { background: none; }", -1, NULL);
	gtk_style_context_add_provider_for_screen(gdk_screen_get_default(),
	        GTK_STYLE_PROVIDER(css), GTK_STYLE_PROVIDER_PRIORITY_APPLICATION);

	GError *err = NULL;
	GdkPixbuf *base = NULL;
	GdkPixbufAnimation *anim = NULL;

	if (base_path) {
		base = gdk_pixbuf_new_from_file(base_path, &err);
		if (!base) {
			fprintf(stderr, "mirai-wallpaper : %s : %s\n", base_path, err->message);
			return 1;
		}
	}
	if (anim_path) {
		anim = gdk_pixbuf_animation_new_from_file(anim_path, &err);
		if (!anim) {
			fprintf(stderr, "mirai-wallpaper : %s : %s\n", anim_path, err->message);
			return 1;
		}
	}

	GdkDisplay *dpy = gdk_display_get_default();
	int n = gdk_display_get_n_monitors(dpy);
	if (n < 1)
		n = 1;
	for (int i = 0; i < n; i++)
		make_window(gdk_display_get_monitor(dpy, i), base, anim);

	fprintf(stderr, "mirai-wallpaper : %d sortie(s) — fond=%s superposition=%s\n",
	        n, base_path ? base_path : "(aucun)",
	        anim_path ? anim_path : "(aucune)");

	gtk_main();
	return 0;
}
