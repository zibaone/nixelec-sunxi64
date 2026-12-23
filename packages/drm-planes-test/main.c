/*
 * drm-planes-test — preuve du scaler DE33 sur les plans VI du H616.
 *
 * Le patch `0001-drm-sun4i-de33-declare-vi-channels-scalable.patch` rouvre les
 * formats YUV des trois plans VI (`scaler_mask = 0x7`) ; `modetest` liste
 * depuis NV12/P010 et Kodi sélectionne le plan vidéo, mais aucun buffer YUV
 * n'a jamais été réellement scanné — Kodi rend en GL et le plan reste à
 * `fb=0`. Ce programme comble le trou : il crée un tampon NV12 (ou P010),
 * y dessine une mire, et le pose sur un plan overlay avec un facteur
 * d'échelle explicite. Si l'image sort juste, le scaler scanne ; sinon, il
 * ne scanne pas, et on le sait sans Kodi, sans JSON-RPC, sans réglages.
 *
 * Usage :
 *   drm-planes-test [-c /dev/dri/card0] [-f nv12|p010] \
 *                   [-s 3840x2160] [-t 1920x1080] [-d 20] [-y]
 *
 *   -s  taille source (celle du tampon)      défaut 3840x2160
 *   -t  taille destination (celle du plan)   défaut 1920x1080
 *   -d  durée d'affichage en secondes        défaut 20
 *   -y  ne pas désactiver le plan en sortie (pour inspecter l'état)
 *
 * Mire : huit barres verticales de luminance croissante et de chrominances
 * distinctes, un cadre blanc d'un pixel et une croix centrale. Le cadre et la
 * croix rendent une erreur de géométrie ou d'échelle immédiatement visible ;
 * les barres colorées rendent une erreur d'ordre des plans (U/V inversés) ou
 * de sous-échantillonnage tout aussi visible.
 */
#define _GNU_SOURCE
#include <errno.h>
#include <fcntl.h>
#include <getopt.h>
#include <stdint.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/mman.h>
#include <unistd.h>

#include <drm_fourcc.h>
#include <xf86drm.h>
#include <xf86drmMode.h>

struct opts {
	const char *card;
	const char *format; /* "nv12" ou "p010" */
	unsigned src_w, src_h;
	unsigned dst_w, dst_h;
	unsigned seconds;
	int keep;
	int list;
	int topo;
};

static void usage(const char *prog)
{
	fprintf(stderr,
		"usage: %s [-c card] [-f nv12|p010|xr24] [-s WxH] [-t WxH] [-d s] [-y]\n       %*s [-l]   -l : liste les modificateurs IN_FORMATS et sort\n",
		prog);
}

static int parse_size(const char *s, unsigned *w, unsigned *h)
{
	char *end = NULL;
	unsigned long v;

	errno = 0;
	v = strtoul(s, &end, 10);
	if (errno || !end || (*end != 'x' && *end != 'X') || v == 0)
		return -1;
	*w = (unsigned)v;
	v = strtoul(end + 1, &end, 10);
	if (errno || !end || *end != '\0' || v == 0)
		return -1;
	*h = (unsigned)v;
	return 0;
}

static const char *fourcc_str(uint32_t f, char out[8])
{
	/* DRM fourcc : quatre caractères, dans l'ordre du define. */
	out[0] = (char)(f & 0xff);
	out[1] = (char)((f >> 8) & 0xff);
	out[2] = (char)((f >> 16) & 0xff);
	out[3] = (char)((f >> 24) & 0xff);
	out[4] = '\0';
	return out;
}

/* Remplit la mire. `bits` = 8 (NV12) ou 10 (P010, stocké en 16 bits). */
static void draw_pattern(void *base, unsigned w, unsigned h, unsigned pitch,
			 unsigned bits)
{
	enum { bars = 8 };  /* constante de compilation : les tables ci-dessous en dependent */
	unsigned x, y;
	unsigned maxv = (1u << bits) - 1;

	for (y = 0; y < h; y++) {
		uint8_t *row = (uint8_t *)base + (size_t)y * pitch;

		for (x = 0; x < w; x++) {
			unsigned bar = (x * bars) / w;
			unsigned luma = maxv * (bar + 1) / (bars + 1);
			unsigned on_frame = (x == 0 || y == 0 || x == w - 1 ||
					     y == h - 1);
			unsigned on_cross = (x == w / 2 || y == h / 2) &&
					    (x % 16 < 2 || y % 16 < 2);

			if (on_frame)
				luma = maxv;
			else if (on_cross)
				luma = 0;

			if (bits == 8)
				row[x] = (uint8_t)luma;
			else
				((uint16_t *)row)[x] = (uint16_t)(luma << 6);
		}
	}

	/* Plan chroma, juste après le plan luma. */
	{
		uint8_t *chroma = (uint8_t *)base + (size_t)h * pitch;
		unsigned cw = w / 2, ch = h / 2;
		/* U et V par barre : des teintes franches, pour voir une
		 * inversion U/V ou un sous-échantillonnage raté. */
		static const int u_ref[bars] = { 128, 90, 200, 160,
						 110, 180, 128, 150 };
		static const int v_ref[bars] = { 128, 200, 90, 60,
						 180, 100, 60, 200 };

		for (y = 0; y < ch; y++) {
			uint16_t *row16;
			uint8_t *row8 = chroma + (size_t)y * pitch;

			if (bits == 16)
				row16 = (uint16_t *)row8;

			for (x = 0; x < cw; x++) {
				unsigned bar = (x * bars) / cw;
				unsigned u = u_ref[bar], v = v_ref[bar];

				if (bits == 8) {
					row8[x * 2] = (uint8_t)u;
					row8[x * 2 + 1] = (uint8_t)v;
				} else {
					row16[x * 2] = (uint16_t)(u << 6);
					row16[x * 2 + 1] = (uint16_t)(v << 6);
				}
			}
		}
	}
}

/* Mire RGB 32 bits : memes barres, en couleurs directes. */
static void draw_rgb_pattern(void *base, unsigned w, unsigned h, unsigned pitch)
{
	enum { bars = 8 };
	static const uint32_t rgb[bars] = {
		0xffffffff, 0xffff0000, 0xff00ff00, 0xff0000ff,
		0xffffff00, 0xff00ffff, 0xffff00ff, 0xff808080,
	};
	unsigned x, y;

	for (y = 0; y < h; y++) {
		uint8_t *row = (uint8_t *)base + (size_t)y * pitch;
		uint32_t *px = (uint32_t *)row;

		for (x = 0; x < w; x++) {
			unsigned on_frame = (x == 0 || y == 0 || x == w - 1 ||
					     y == h - 1);
			unsigned on_cross = (x == w / 2 || y == h / 2) &&
					    (x % 16 < 2 || y % 16 < 2);

			px[x] = on_frame ? 0xffffffff
				 : on_cross ? 0xff000000
					    : rgb[(x * bars) / w];
		}
	}
}


/* Affiche les proprietes du plan et force `zpos` au maximum : sans ca, un
 * plan overlay reste derriere le plan primaire opaque de la console (ou
 * derriere le plan GUI de Kodi, qui se declare a zpos 2) et l'image existe
 * sans jamais etre visible. Mesure du 2026-12-02 : plan programme, commit
 * sans erreur, ecran inchange. */
static int force_top_zpos(int fd, uint32_t plane_id)
{
	drmModeObjectProperties *props;
	uint32_t zpos_id = 0, alpha_id = 0;
	uint64_t zpos_max = 0;

	props = drmModeObjectGetProperties(fd, plane_id, DRM_MODE_OBJECT_PLANE);
	if (!props)
		return -1;

	for (uint32_t i = 0; i < props->count_props; i++) {
		drmModePropertyRes *prop = drmModeGetProperty(fd, props->props[i]);

		if (!prop)
			continue;
		if (!strcmp(prop->name, "zpos")) {
			zpos_id = prop->prop_id;
			zpos_max = prop->values[1];
		} else if (!strcmp(prop->name, "alpha")) {
			alpha_id = prop->prop_id;
		}
		drmModeFreeProperty(prop);
	}

	if (alpha_id)
		drmModeObjectSetProperty(fd, plane_id, DRM_MODE_OBJECT_PLANE,
					 alpha_id, 0xffff);

	drmModeFreeObjectProperties(props);

	if (!zpos_id) {
		fprintf(stderr, "pas de propriete zpos sur ce plan\n");
		return -1;
	}
	if (drmModeObjectSetProperty(fd, plane_id, DRM_MODE_OBJECT_PLANE,
				     zpos_id, zpos_max)) {
		fprintf(stderr, "zpos : %s\n", strerror(errno));
		return -1;
	}

	printf("zpos      : force a %llu (opacite maximale)\n",
	       (unsigned long long)zpos_max);
	return 0;
}


/* Liste, pour chaque plan, les couples (modificateur -> formats) annonces
 * dans le blob IN_FORMATS. C'est ce blob, et lui seul, qui decide si Kodi
 * accepte un buffer AFBC (CDRMPlane::SupportsFormatAndModifier). */
static void list_planes(int fd)
{
	drmModePlaneRes *pres;
	struct drm_format_modifier_blob *blob_hdr;
	uint32_t *fmt;
	uint64_t *mods;
	unsigned nfmt, nmod;

	pres = drmModeGetPlaneResources(fd);
	if (!pres)
		return;

	for (uint32_t i = 0; i < pres->count_planes; i++) {
		drmModePlane *p = drmModeGetPlane(fd, pres->planes[i]);
		drmModeObjectProperties *props;
		uint32_t blob_id = 0;
		drmModePropertyBlobRes *blob;
		char name[8];

		if (!p)
			continue;
		props = drmModeObjectGetProperties(fd, p->plane_id,
						   DRM_MODE_OBJECT_PLANE);
		if (!props) {
			drmModeFreePlane(p);
			continue;
		}
		for (uint32_t k = 0; k < props->count_props; k++) {
			drmModePropertyRes *prop = drmModeGetProperty(fd, props->props[k]);

			if (prop && !strcmp(prop->name, "IN_FORMATS"))
				blob_id = (uint32_t)props->prop_values[k];
			drmModeFreeProperty(prop);
		}
		printf("plan %u", p->plane_id);
		if (!blob_id) {
			printf(" : pas d'IN_FORMATS\n");
			goto next;
		}
		blob = drmModeGetPropertyBlob(fd, blob_id);
		if (!blob) {
			printf(" : blob illisible\n");
			goto next;
		}
		if (blob->length < sizeof(*blob_hdr)) {
			printf(" : blob trop court\n");
			drmModeFreePropertyBlob(blob);
			goto next;
		}
		blob_hdr = (struct drm_format_modifier_blob *)blob->data;
		fmt = (uint32_t *)((char *)blob->data + blob_hdr->formats_offset);
		mods = (uint64_t *)((char *)blob->data + blob_hdr->modifiers_offset);
		nfmt = blob_hdr->count_formats;
		nmod = blob_hdr->count_modifiers;
		printf(" : %u formats, %u modificateurs\n", nfmt, nmod);

		for (unsigned m = 0; m < nmod; m++) {
			struct drm_format_modifier *fm =
				(struct drm_format_modifier *)&mods[m * 2];
			int first = 1;

			printf("   mod 0x%016llx :",
			       (unsigned long long)fm->modifier);
			for (unsigned f = 0; f < 64; f++) {
				if (!(fm->formats & (1ULL << f)))
					continue;
				if (fm->offset + f >= nfmt)
					continue;
				printf("%s%s", first ? "" : ",",
				       fourcc_str(fmt[fm->offset + f], name));
				first = 0;
			}
			printf("\n");
		}
		drmModeFreePropertyBlob(blob);
next:
		drmModeFreeObjectProperties(props);
		drmModeFreePlane(p);
	}
	drmModeFreePlaneResources(pres);
}



/* Geometrie reelle du framebuffer d'un plan : c'est le seul moyen de savoir ce
 * que Kodi livre au plan natif (format, pitch, offsets). Un plan qui affiche
 * des blocs alors que la mire du meme format sort nette a un probleme de
 * geometrie, pas de decompresseur. */
static void dump_fb(int fd, uint32_t fb_id)
{
	drmModeFB2 *f = drmModeGetFB2(fd, fb_id);

	if (!f) {
		printf("    fb %u : drmModeGetFB2 indisponible\n", fb_id);
		return;
	}
	printf("    fb %u : %ux%u fmt=%c%c%c%c mod=0x%016llx pitches=%u/%u/%u offsets=%u/%u/%u\n",
	       fb_id, f->width, f->height,
	       f->pixel_format & 0xff, (f->pixel_format >> 8) & 0xff,
	       (f->pixel_format >> 16) & 0xff, (f->pixel_format >> 24) & 0xff,
	       (unsigned long long)f->modifier,
	       f->pitches[0], f->pitches[1], f->pitches[2],
	       f->offsets[0], f->offsets[1], f->offsets[2]);
	drmModeFreeFB2(f);
}

/* Topologie : qui peut piloter quoi, et qui pilote quoi en ce moment.
 * C'est la question qui bloque l'AFBC : un plan ne traverse pas les CRTC,
 * et le seul canal dote d'un decompresseur est le canal 0 (mixer 0). */
static void dump_topology(int fd)
{
	drmModeRes *res = drmModeGetResources(fd);
	const char *types[] = { "?", "DAC", "VGA", "DVI-I", "DVI-D", "DVI-A",
				"composite", "SVIDEO", "LVDS", "component",
				"9-pin DIN", "HDMI-A", "HDMI-B", "TV", "eDP",
				"virtual", "DSI", "DPI" };

	if (!res)
		return;

	for (int i = 0; i < res->count_crtcs; i++) {
		drmModeCrtc *c = drmModeGetCrtc(fd, res->crtcs[i]);

		printf("CRTC %u : bit %d, mode %s", res->crtcs[i], i,
		       (c && c->mode_valid) ? "actif" : "inactif");
		if (c && c->mode_valid)
			printf(" (%ux%u)", c->mode.hdisplay, c->mode.vdisplay);
		printf(", fb=%u\n", c ? c->buffer_id : 0);
		drmModeFreeCrtc(c);
	}

	for (int i = 0; i < res->count_connectors; i++) {
		drmModeConnector *k = drmModeGetConnector(fd, res->connectors[i]);

		if (!k)
			continue;
		printf("connecteur %u (%s) : %s", k->connector_id,
		       k->connector_type < 18 ? types[k->connector_type] : "?",
		       k->connection == DRM_MODE_CONNECTED ? "connecte" : "deconnecte");
		if (k->encoder_id) {
			drmModeEncoder *e = drmModeGetEncoder(fd, k->encoder_id);

			if (e) {
				printf(", encodeur %u, crtc %u, possible_crtcs=0x%x",
				       e->encoder_id, e->crtc_id, e->possible_crtcs);
				drmModeFreeEncoder(e);
			}
		}
		printf(", %d mode(s)\n", k->count_modes);
		drmModeFreeConnector(k);
	}

	{
		drmModePlaneRes *pr = drmModeGetPlaneResources(fd);

		for (uint32_t i = 0; pr && i < pr->count_planes; i++) {
			drmModePlane *pl = drmModeGetPlane(fd, pr->planes[i]);

			if (!pl)
				continue;
			printf("plan %u : possible_crtcs=0x%x, crtc=%u, fb=%u\n",
			       pl->plane_id, pl->possible_crtcs, pl->crtc_id,
			       pl->fb_id);
			if (pl->fb_id)
				dump_fb(fd, pl->fb_id);
			drmModeFreePlane(pl);
		}
		if (pr)
			drmModeFreePlaneResources(pr);
	}
	drmModeFreeResources(res);
}

int main(int argc, char **argv)
{
	struct opts o = {
		.card = "/dev/dri/card0",
		.format = "nv12",
		.src_w = 3840,
		.src_h = 2160,
		.dst_w = 1920,
		.dst_h = 1080,
		.seconds = 20,
		.keep = 0,
	};
	uint32_t fourcc, bpp;
	int opt, fd, ret = 1;
	drmModeRes *res = NULL;
	drmModePlaneRes *pres = NULL;
	drmModePlane *plane = NULL;
	drmModeCrtc *crtc = NULL;
	struct drm_mode_create_dumb dumb = { 0 };
	uint32_t handles[2], pitches[2], offsets[2], fb_id = 0;
	void *map = NULL;
	char name[8];

	while ((opt = getopt(argc, argv, "c:f:s:t:d:ylTh")) != -1) {
		switch (opt) {
		case 'c':
			o.card = optarg;
			break;
		case 'f':
			o.format = optarg;
			break;
		case 's':
			if (parse_size(optarg, &o.src_w, &o.src_h)) {
				usage(argv[0]);
				return 2;
			}
			break;
		case 't':
			if (parse_size(optarg, &o.dst_w, &o.dst_h)) {
				usage(argv[0]);
				return 2;
			}
			break;
		case 'd':
			o.seconds = (unsigned)strtoul(optarg, NULL, 10);
			break;
		case 'y':
			o.keep = 1;
			break;
		case 'l':
			o.list = 1;
			break;
		case 'T':
			o.topo = 1;
			break;
		default:
			usage(argv[0]);
			return 2;
		}
	}

	if (!strcmp(o.format, "nv12")) {
		fourcc = DRM_FORMAT_NV12;
		bpp = 8;
	} else if (!strcmp(o.format, "p010")) {
		fourcc = DRM_FORMAT_P010;
		bpp = 16;
	} else if (!strcmp(o.format, "xr24")) {
		/* Temoin : RGB sur le meme plan, sans passer par le scaler. */
		fourcc = DRM_FORMAT_XRGB8888;
		bpp = 32;
	} else {
		fprintf(stderr, "format inconnu : %s\n", o.format);
		return 2;
	}

	fd = open(o.card, O_RDWR);
	if (fd < 0) {
		fprintf(stderr, "open %s : %s\n", o.card, strerror(errno));
		return 1;
	}

	if (o.topo) {
		dump_topology(fd);
		close(fd);
		return 0;
	}

	if (o.list) {
		list_planes(fd);
		close(fd);
		return 0;
	}

	/* Poser un plan exige d'être maître DRM : sans ça le noyau répond
	 * EACCES, ce qui n'a rien à voir avec le format ou le scaler. */
	if (drmSetMaster(fd))
		fprintf(stderr, "avertissement : drmSetMaster : %s\n",
			strerror(errno));

	res = drmModeGetResources(fd);
	if (!res) {
		fprintf(stderr, "drmModeGetResources : %s\n", strerror(errno));
		goto out;
	}

	/* CRTC déjà actif (la console fbcon en tient un) : on ne veut pas
	 * changer le mode, seulement poser un plan par-dessus. */
	for (int i = 0; i < res->count_crtcs; i++) {
		drmModeCrtc *c = drmModeGetCrtc(fd, res->crtcs[i]);

		if (c && c->mode_valid) {
			crtc = c;
			break;
		}
		drmModeFreeCrtc(c);
	}
	if (!crtc) {
		fprintf(stderr,
			"aucun CRTC actif : la console doit tenir l'écran\n");
		goto out;
	}

	printf("carte     : %s\n", o.card);
	printf("crtc      : %u  mode %ux%u\n", crtc->crtc_id,
	       crtc->mode.hdisplay, crtc->mode.vdisplay);
	printf("source    : %ux%u %s\n", o.src_w, o.src_h, o.format);
	printf("dest      : %ux%u (facteur %.2f)\n", o.dst_w, o.dst_h,
	       (double)o.src_w / (double)o.dst_w);

	pres = drmModeGetPlaneResources(fd);
	if (!pres) {
		fprintf(stderr, "drmModeGetPlaneResources : %s\n",
			strerror(errno));
		goto out;
	}

	/* On cherche un plan overlay rattachable à ce CRTC et qui annonce le
	 * format demandé : c'est exactement ce que `scaler_mask = 0x7` a
	 * rouvert pour les canaux VI 0-2. */
	for (uint32_t i = 0; i < pres->count_planes; i++) {
		drmModePlane *p = drmModeGetPlane(fd, pres->planes[i]);
		int crtc_idx = -1;

		if (!p)
			continue;

		for (int c = 0; c < res->count_crtcs; c++)
			if (res->crtcs[c] == crtc->crtc_id)
				crtc_idx = c;
		if (crtc_idx < 0 || !(p->possible_crtcs & (1u << crtc_idx))) {
			drmModeFreePlane(p);
			continue;
		}
		for (uint32_t f = 0; f < p->count_formats; f++) {
			if (p->formats[f] != fourcc)
				continue;
			plane = p;
			break;
		}
		if (plane) {
			printf("plan      : %u (overlay), formats :", plane->plane_id);
			for (uint32_t f = 0; f < plane->count_formats; f++)
				printf(" %s", fourcc_str(plane->formats[f], name));
			printf("\n");
			break;
		}
		drmModeFreePlane(p);
	}
	if (!plane) {
		fprintf(stderr,
			"aucun plan overlay ne propose %s sur ce CRTC\n",
			fourcc_str(fourcc, name));
		goto out;
	}

	/* Tampon : le plan chroma suit le plan luma, donc on réserve une
	 * hauteur de 1,5× et la même foulée pour les deux. */
	dumb.width = o.src_w;
	dumb.height = (bpp == 32) ? o.src_h : o.src_h * 3 / 2;
	dumb.bpp = bpp;
	if (drmIoctl(fd, DRM_IOCTL_MODE_CREATE_DUMB, &dumb)) {
		fprintf(stderr, "CREATE_DUMB %ux%u bpp=%u : %s\n", o.src_w,
			o.src_h * 3 / 2, bpp, strerror(errno));
		goto out;
	}

	handles[0] = handles[1] = dumb.handle;
	pitches[0] = pitches[1] = dumb.pitch;
	offsets[0] = 0;
	offsets[1] = dumb.pitch * o.src_h;

	if (drmModeAddFB2(fd, o.src_w, o.src_h, fourcc, handles, pitches,
			  offsets, &fb_id, 0)) {
		fprintf(stderr, "AddFB2 %s pitch=%u : %s\n",
			fourcc_str(fourcc, name), dumb.pitch, strerror(errno));
		goto out;
	}

	{
		struct drm_mode_map_dumb mreq = { 0 };

		mreq.handle = dumb.handle;
		if (drmIoctl(fd, DRM_IOCTL_MODE_MAP_DUMB, &mreq)) {
			fprintf(stderr, "MAP_DUMB : %s\n", strerror(errno));
			goto out;
		}
		map = mmap(NULL, dumb.size, PROT_READ | PROT_WRITE,
			   MAP_SHARED, fd, mreq.offset);
		if (map == MAP_FAILED) {
			map = NULL;
			fprintf(stderr, "mmap : %s\n", strerror(errno));
			goto out;
		}
	}

	if (bpp == 32)
		draw_rgb_pattern(map, o.src_w, o.src_h, dumb.pitch);
	else
		draw_pattern(map, o.src_w, o.src_h, dumb.pitch, bpp == 16 ? 16 : 8);
	msync(map, dumb.size, MS_SYNC);

	printf("fb        : %u  handle %u  pitch %u  taille %llu octets\n", fb_id,
	       dumb.handle, dumb.pitch, (unsigned long long)dumb.size);

	/* src_w/src_h sont en 16.16 : on annonce la taille du tampon, et on
	 * demande la taille destination — c'est là que le scaler travaille. */
	if (drmModeSetPlane(fd, plane->plane_id, crtc->crtc_id, fb_id, 0, 0, 0,
			    o.dst_w, o.dst_h, 0, 0, o.src_w << 16,
			    o.src_h << 16)) {
		fprintf(stderr, "SetPlane : %s\n", strerror(errno));
		goto out;
	}

	{
		drmModePlane *now = drmModeGetPlane(fd, plane->plane_id);

		if (now) {
			printf("apres SetPlane : fb_id=%u crtc_id=%u\n", now->fb_id,
			       now->crtc_id);
			if (now->fb_id != fb_id) {
				fprintf(stderr,
					"le noyau n'a pas retenu le framebuffer\n");
				drmModeFreePlane(now);
				goto out;
			}
			drmModeFreePlane(now);
		}
	}

	force_top_zpos(fd, plane->plane_id);

	printf("mire affichée %u s — la barre la plus claire est en haut à droite,\n",
	       o.seconds);
	printf("le cadre blanc et la croix doivent être nets, non bavés.\n");
	fflush(stdout);
	sleep(o.seconds);

	ret = 0;

out:
	if (map && map != MAP_FAILED)
		munmap(map, dumb.size);
	if (fd >= 0) {
		if (plane && !o.keep)
			drmModeSetPlane(fd, plane->plane_id, crtc->crtc_id, 0, 0,
					0, 0, 0, 0, 0, 0, 0, 0);
		if (fb_id)
			drmModeRmFB(fd, fb_id);
		if (dumb.handle)
			drmIoctl(fd, DRM_IOCTL_MODE_DESTROY_DUMB, &dumb);
	}
	drmModeFreePlane(plane);
	drmModeFreePlaneResources(pres);
	drmModeFreeCrtc(crtc);
	drmModeFreeResources(res);
	drmDropMaster(fd);
	close(fd);
	return ret;
}
