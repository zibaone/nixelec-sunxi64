// SPDX-License-Identifier: GPL-2.0-or-later
/*
 * Copyright (C) Jernej Skrabec <jernej.skrabec@gmail.com>
 */

#include <linux/device.h>
#include <linux/module.h>
#include <linux/regmap.h>
#include <linux/spinlock.h>
#include <drm/drm_blend.h>
#include <drm/drm_vblank.h>
#include <drm/drm_vblank_work.h>
#include <drm/drm_fb_dma_helper.h>
#include <drm/drm_framebuffer.h>
#include <drm/drm_gem_dma_helper.h>
#include <drm/drm_plane.h>
#include <drm/drm_print.h>
#include <uapi/drm/drm_fourcc.h>

#include "sun50i_afbc.h"
#include "sun8i_mixer.h"

static u32 sun50i_afbc_get_base(struct sun8i_layer *layer)
{
	/*
	 * DE33 : le bloc FBD est a channel * DE33_CH_SIZE + 0x5000, sans le
	 * DE33_CH_BASE (0x1000) que porte sun8i_channel_base(). Ajouter ce
	 * 0x1000 ecrit une page trop loin et rien ne latch (mesure du
	 * 2026-12-03 : 0x1106000 lu a zero alors que le driver y ecrivait).
	 */
	if (layer->cfg->de_type == SUN8I_MIXER_DE33)
		return layer->channel * DE33_CH_SIZE + SUN50I_AFBC_DE33_OFFSET;

	return sun8i_channel_base(layer) + SUN50I_AFBC_DE3_OFFSET;
}

bool sun50i_afbc_format_mod_supported(struct sun8i_layer *layer,
				      u32 format, u64 modifier)
{
	u64 mode;

	if (modifier == DRM_FORMAT_MOD_INVALID)
		return false;

	if (modifier == DRM_FORMAT_MOD_LINEAR) {
		if (format == DRM_FORMAT_YUV420_8BIT ||
		    format == DRM_FORMAT_YUV420_10BIT ||
		    format == DRM_FORMAT_Y210)
			return false;
		return true;
	}

	if (layer->cfg->de_type == SUN8I_MIXER_DE2)
		return false;

	/* DE33 ne fournit pas de decompresseur sur tous les canaux physiques :
	 * seul BIT(0) en a un sur H616. Exposer l'AFBC sur un canal qui n'en a
	 * pas fige le DE (commit KMS qui ne se termine jamais, mesure du jour). */
	if (!(sun50i_afbc_channel_mask(layer->cfg->afbc_mask) &
	      BIT(layer->channel)))
		return false;

	mode = AFBC_FORMAT_MOD_BLOCK_SIZE_16x16 |
	       AFBC_FORMAT_MOD_SPARSE |
	       AFBC_FORMAT_MOD_SPLIT;

	switch (format) {
	case DRM_FORMAT_RGBA8888:
	case DRM_FORMAT_RGB888:
	case DRM_FORMAT_RGB565:
	case DRM_FORMAT_RGBA4444:
	case DRM_FORMAT_RGBA5551:
	case DRM_FORMAT_RGBA1010102:
		mode |= AFBC_FORMAT_MOD_YTR;
		break;
	case DRM_FORMAT_YUYV:
	case DRM_FORMAT_Y210:
	case DRM_FORMAT_YUV420_8BIT:
	case DRM_FORMAT_YUV420_10BIT:
		break;
	default:
		return false;
	}

	return modifier == DRM_FORMAT_MOD_ARM_AFBC(mode);
}

/*
 * Deux leviers de diagnostic, pour comparer a chaud avec la version amont
 * (sun50i_afbc.c de la serie DE33) sans reconstruire le noyau :
 *  - fmt_seq : valeur ecrite dans FBD_FMT_SEQ (0 = ne rien ecrire) ;
 *  - rewrite_always : reecrire toute la configuration FBD a chaque image,
 *    comme le fait la version amont, au lieu de la mettre en cache.
 */
static unsigned int afbc_fmt_seq = SUN50I_FBD_FMT_SEQ_CANONICAL;
module_param_named(fmt_seq, afbc_fmt_seq, uint, 0644);
MODULE_PARM_DESC(fmt_seq, "Valeur de FBD_FMT_SEQ (0 = ne pas ecrire)");

static bool afbc_rewrite_always = false;
module_param_named(rewrite_always, afbc_rewrite_always, bool, 0644);
MODULE_PARM_DESC(rewrite_always, "Reecrire la configuration FBD a chaque image");

/*
 * Reglages retenus par defaut, mesures du 2026-12-05 sur OrangePi Zero 3 en
 * 3840x2160@30, P010 AFBC :
 *   - vendor_align=1   : BLK_SIZE sur les rangees de l'allocation, COLOR
 *                        derives des profondeurs. Sans cela, grands blocs
 *                        rouges scintillants ;
 *   - ovl_src=1        : OVL_SIZE dans l'espace source, comme le BSP. En 1:1
 *                        src_w == dst_w, donc la valeur programmee ne change
 *                        pas ; des que la video est mise a l'echelle, elle
 *                        n'est plus la fenetre de sortie ;
 *   - wait_vblank=1    : le bloc FBD n'est pas couvert par le double-buffering
 *                        du mixer ; programme en pleine trame, l'adresse bascule
 *                        au milieu du balayage et le bas de l'image est corrompu.
 *   - rewrite_always=0 : reecrire la configuration complete dans la fenetre de
 *                        blanking la deborde et mord sur le debut du balayage
 *                        (pixels bruites residuels). Seule l'adresse change.
 */

/*
 * Alignement sur le pilote constructeur (de_fbd_atw.c du BSP DE33) :
 *  - BLK_SIZE compte les rangees de blocs de l'allocation, (hauteur + 4) / 16 ;
 *  - OVL_SIZE vient de chn_info->ovl_win, c'est-a-dire de l'espace source
 *    (de_rtmx_chn_calc_size) ; notre valeur historique (fenetre de sortie)
 *    n'est indistinguable qu'en 1:1, d'ou le parametre ovl_src ;
 *  - COLOR0/COLOR1 sont derives des profondeurs de composantes ;
 *  - FBD_FMT_SEQ n'existe pas dans la structure de registres DE33.
 */
static bool afbc_wait_vblank = true;

/* Latch v1 : le TCON ecrit LADDR/HADDR dans son thread, avant l'event de flip.
 * Defaut desactive : l'A/B wait_vblank reste reproductible sans rebuild. */
static bool afbc_latch;
module_param_named(latch, afbc_latch, bool, 0644);
MODULE_PARM_DESC(latch, "Latcher l'adresse FBD dans le thread IRQ TCON (v1)");

static DEFINE_SPINLOCK(afbc_latch_lock);
static struct regmap *latch_regs;
static u32 latch_base;
static u64 latch_addr;
static bool latch_armed;

bool sun50i_afbc_latch_enabled(void)
{
	return afbc_latch;
}
EXPORT_SYMBOL_GPL(sun50i_afbc_latch_enabled);

bool sun50i_afbc_latch_take(struct regmap **regs, u32 *base, u64 *addr)
{
	unsigned long flags;
	bool armed;

	spin_lock_irqsave(&afbc_latch_lock, flags);
	armed = latch_armed;
	if (armed) {
		*regs = latch_regs;
		*base = latch_base;
		*addr = latch_addr;
		latch_armed = false;
	}
	spin_unlock_irqrestore(&afbc_latch_lock, flags);
	return armed;
}
EXPORT_SYMBOL_GPL(sun50i_afbc_latch_take);

void sun50i_afbc_latch_disarm(void)
{
	unsigned long flags;

	spin_lock_irqsave(&afbc_latch_lock, flags);
	latch_armed = false;
	spin_unlock_irqrestore(&afbc_latch_lock, flags);
}
EXPORT_SYMBOL_GPL(sun50i_afbc_latch_disarm);

/*
 * Variante sans attente bloquante : le bloc FBD est programme depuis une tache
 * de vblank, qui s'execute au debut du blanking avant l'evenement de vblank
 * qui clot le commit. Meme garantie que wait_vblank, sans immobiliser le
 * worker de commit pendant une periode de trame.
 */
static bool afbc_vblank_work;
module_param_named(wait_vblank, afbc_wait_vblank, bool, 0644);
MODULE_PARM_DESC(wait_vblank, "Attendre le debut du vblank avant de programmer le bloc FBD");

static bool afbc_vendor_align = true;
module_param_named(vendor_align, afbc_vendor_align, bool, 0644);
MODULE_PARM_DESC(vendor_align, "Suivre le BSP DE33 (BLK_SIZE, OVL_SIZE, COLOR, pas de FMT_SEQ)");

/*
 * OVL_SIZE du bloc FBD. Le BSP l'ecrit depuis chn_info->ovl_win, qui est dans
 * l'espace source (de_rtmx_chn_calc_size : lay_win->width = crop32[i].width,
 * coordonnees converties ecran -> source par de_vsu_calc_ovl_coord). Notre
 * valeur historique (fenetre de sortie) n'est indistinguable qu'en 1:1 : des
 * que la video est mise a l'echelle, le FBD est configure pour une fenetre
 * plus grande que son image.
 *
 * Defaut : espace source, comme le BSP. En 1:1 src_w == dst_w, donc la
 * programmation ne change pas ; ovl_src=0 restaure l'ancien comportement
 * (fenetre de sortie) pour comparer sur banc sans reconstruire le noyau.
 */
static bool afbc_ovl_src = true;
module_param_named(ovl_src, afbc_ovl_src, bool, 0644);
MODULE_PARM_DESC(ovl_src, "OVL_SIZE du FBD depuis la source (BSP, defaut) au lieu de la sortie");

/*
 * Surcharges de diagnostic, pour couvrir sans rebuild les quatre champs que le
 * BSP DE33 derive de l'en-tete AFBC du tampon (de_fbd_get_info) et non du
 * fourcc DRM : format d'entree, SBS0/SBS1, COLOR0/COLOR1, couleur de fond.
 * Le BSP les relit a chaque image dans l'en-tete que le VE a ecrit ; notre
 * pilote les deduit du fourcc, ce qui n'est correct que si l'en-tete dit la
 * meme chose.
 */
static int afbc_in_fmt = -1;
module_param_named(in_fmt, afbc_in_fmt, int, 0644);
MODULE_PARM_DESC(in_fmt, "Code FBD_FMT.IN_FMT force (-1 = deduit du format DRM)");

static int afbc_sbs = -1;
module_param_named(sbs, afbc_sbs, int, 0644);
MODULE_PARM_DESC(sbs, "SBS0/SBS1 forces (sbs0 | sbs1 << 2, -1 = deduit du format DRM)");

static bool afbc_color_bsp;
module_param_named(color_bsp, afbc_color_bsp, bool, 0644);
MODULE_PARM_DESC(color_bsp, "COLOR0/COLOR1 derives des profondeurs de composantes (BSP)");

static unsigned int afbc_bg_color;
module_param_named(bg_color, afbc_bg_color, uint, 0644);
MODULE_PARM_DESC(bg_color, "Valeur brute de FBD_OVL_BG_COLOR (defaut 0 ; BSP 0xff000000)");

/*
 * Masque des canaux qui exposent l'AFBC. La config DE33 n'en donne qu'un sur
 * H616 (BIT(0)) ; la surcharge sert a verifier la carte des decompresseurs,
 * avec le risque connu : un canal sans decompresseur fige le DE.
 */
static unsigned int afbc_mask_override = ~0U;
module_param_named(afbc_mask, afbc_mask_override, uint, 0644);
MODULE_PARM_DESC(afbc_mask, "Canaux exposant l'AFBC (0xffffffff = masque de la config DE33)");

/*
 * Contrainte de ligne du scaler. Le BSP saute de_vsu_fix_big_size() des que
 * fbd_en est pose (de_rtmx.c), donc aucune coupure horizontale en AFBC. Une
 * limite explicite teste l'hypothese "la ligne du scaler tient deux fois moins
 * de pixels en 10 bits" ; 0 garde le comportement mesure du BSP.
 */
static unsigned int afbc_lb_max;
module_param_named(lb_max, afbc_lb_max, uint, 0644);
MODULE_PARM_DESC(lb_max, "Largeur source max du scaler en AFBC (0 = aucune limite, comme le BSP)");

static bool afbc_v_ability;
module_param_named(v_ability, afbc_v_ability, bool, 0644);
MODULE_PARM_DESC(v_ability, "Appliquer le decoupage vertical de debit en AFBC (le BSP le saute)");

unsigned int sun50i_afbc_channel_mask(unsigned int cfg_mask)
{
	return afbc_mask_override == ~0U ? cfg_mask : afbc_mask_override;
}

unsigned int sun50i_afbc_scanline_limit(void)
{
	return afbc_lb_max;
}

bool sun50i_afbc_v_ability(void)
{
	return afbc_v_ability;
}

/*
 * Force une reecriture quand la valeur d'un parametre change. La cle couvre
 * tous les reglages qui entrent dans la programmation statique du bloc FBD,
 * sinon une bascule a chaud ne reprogrammerait rien.
 */
static u64 afbc_mode_applied = ~0ULL;
static u32 afbc_bg_applied = ~0U;

static u64 sun50i_afbc_mode_key(void)
{
	u64 key = afbc_fmt_seq;

	key |= (u64)(afbc_vendor_align ? 1 : 0) << 32;
	key |= (u64)(afbc_ovl_src ? 1 : 0) << 33;
	key |= (u64)((afbc_in_fmt + 1) & 0xff) << 34;
	key |= (u64)((afbc_sbs + 1) & 0x1f) << 42;
	key |= (u64)(afbc_color_bsp ? 1 : 0) << 47;

	return key;
}

/*
 * Enveloppe de la tache de vblank : drm_vblank_work doit etre le premier
 * membre pour que to_drm_vblank_work() retrouve la structure.
 */
struct sun50i_afbc_vbwork {
	struct drm_vblank_work work;
	struct sun8i_afbc_cache *cache;
};

static void sun50i_afbc_vblank_program(struct kthread_work *kwork)
{
	struct drm_vblank_work *work = to_drm_vblank_work(kwork);
	struct sun50i_afbc_vbwork *vb =
		container_of(work, struct sun50i_afbc_vbwork, work);
	struct sun8i_afbc_cache *cache = vb->cache;
	struct sun8i_layer *layer = cache->layer;
	u32 base = sun50i_afbc_get_base(layer);

	if (!cache->pending)
		return;

	cache->pending = false;
	regmap_write(layer->regs, SUN50I_FBD_LADDR(base),
		     lower_32_bits(cache->pending_addr));
	regmap_write(layer->regs, SUN50I_FBD_HADDR(base),
		     upper_32_bits(cache->pending_addr));
}

/*
 * Profondeurs de composantes telles que le BSP les lit dans l'en-tete AFBC
 * (de_fbd_get_info, de_fbd_atw.c) : Y/R, U/G, V/B, A. Les canaux G et B des
 * formats RGB y portent un bit de plus que la valeur nominale, et l'alpha de
 * RGBA1010102 vaut 2.
 */
static void sun50i_afbc_component_depths(u32 format, u32 depth[4])
{
	depth[0] = 8;
	depth[1] = 8;
	depth[2] = 8;
	depth[3] = 0;

	switch (format) {
	case DRM_FORMAT_RGBA8888:
		depth[1] = 9;
		depth[2] = 9;
		depth[3] = 8;
		break;
	case DRM_FORMAT_RGB888:
		depth[1] = 9;
		depth[2] = 9;
		break;
	case DRM_FORMAT_RGB565:
		depth[0] = 6;
		depth[1] = 7;
		depth[2] = 7;
		break;
	case DRM_FORMAT_RGBA4444:
		depth[0] = 4;
		depth[1] = 5;
		depth[2] = 5;
		depth[3] = 4;
		break;
	case DRM_FORMAT_RGBA5551:
		depth[0] = 5;
		depth[1] = 6;
		depth[2] = 6;
		depth[3] = 1;
		break;
	case DRM_FORMAT_RGBA1010102:
		depth[0] = 10;
		depth[1] = 11;
		depth[2] = 11;
		depth[3] = 2;
		break;
	case DRM_FORMAT_YUYV:
	case DRM_FORMAT_YUV420_8BIT:
		break;
	case DRM_FORMAT_Y210:
	case DRM_FORMAT_YUV420_10BIT:
		depth[0] = 10;
		depth[1] = 10;
		depth[2] = 10;
		break;
	}
}

static void sun50i_afbc_latch_arm(struct sun8i_layer *layer, u32 base,
				  dma_addr_t addr)
{
	unsigned long flags;

	spin_lock_irqsave(&afbc_latch_lock, flags);
	latch_regs = layer->regs;
	latch_base = base;
	latch_addr = addr;
	latch_armed = true;
	spin_unlock_irqrestore(&afbc_latch_lock, flags);
}

void sun50i_afbc_atomic_update(struct sun8i_layer *layer,
			       struct drm_plane *plane)
{
	struct drm_plane_state *state = plane->state;
	struct drm_framebuffer *fb = state->fb;
	const struct drm_format_info *format = fb->format;
	struct drm_gem_dma_object *gem;
	struct sun8i_afbc_cache *cache = &layer->afbc_cache;
	u32 base, val, src_w, src_h;
	u32 def_color0, def_color1, ctl, fmt_val;
	u32 ovl_w, ovl_h;
	dma_addr_t dma_addr;
	u64 key;
	bool rewrite, latch_ok;

	base = sun50i_afbc_get_base(layer);

	/*
	 * Le bloc FBD (base + 0x5000) est hors du jeu de registres de couche que
	 * le mixer bascule via GLOBAL_DBUFF : une ecriture en pleine trame change
	 * l'adresse de balayage au milieu de l'image. Le latch v1 ne couvre que
	 * le flip "meme config, nouvelle adresse" : toute reecriture de la config
	 * reste sur le chemin lent avec wait_vblank.
	 */

	key = sun50i_afbc_mode_key();
	if (afbc_mode_applied != key || afbc_bg_applied != afbc_bg_color) {
		afbc_mode_applied = key;
		afbc_bg_applied = afbc_bg_color;
		cache->valid = false;
	}

	src_w = drm_rect_width(&state->src) >> 16;
	src_h = drm_rect_height(&state->src) >> 16;

	/*
	 * La configuration statique du bloc FBD n'est reecrite que lorsqu'elle
	 * change. La reecrire a chaque image fait tomber des ecritures au milieu
	 * d'un balayage et le decompresseur relit alors un en-tete incoherent,
	 * ce qui casse quelques blocs de 16x16. Mesure du 2026-12-04 : image
	 * figee parfaitement propre (aucun commit, donc aucune reecriture),
	 * blocs en flux continu.
	 */
	ctl = SUN50I_FBD_CTL_GLB_ALPHA(state->alpha >> 8) |
	      SUN50I_FBD_CTL_CLK_GATE | SUN50I_FBD_CTL_FBD_EN;
	if (!format->has_alpha)
		ctl |= SUN50I_FBD_CTL_ALPHA_MODE_LAYER;
	else if (state->alpha == DRM_BLEND_ALPHA_OPAQUE)
		ctl |= SUN50I_FBD_CTL_ALPHA_MODE_PIXEL;
	else
		ctl |= SUN50I_FBD_CTL_ALPHA_MODE_COMBINED;

	/* L'adresse du tampon doit etre programmee avant la reactivation du bloc
	 * FBD, et non apres : dans l'ordre inverse le DE relance un balayage sur
	 * l'ancienne adresse puis bascule en cours de trame, ce qui corrompt la
	 * partie basse de l'image a chaque nouvelle image (mesure du 2026-12-05 :
	 * image figee correcte, seule la lecture animee est affectee). */
	gem = drm_fb_dma_get_gem_obj(fb, 0);
	if (!gem)
		return;

	DRM_DEBUG_DRIVER("Using GEM @ %pad\n", &gem->dma_addr);
	dma_addr = gem->dma_addr + fb->offsets[0];

	latch_ok = afbc_latch && state->crtc &&
		   layer->cfg->de_type == SUN8I_MIXER_DE33 &&
		   !afbc_vblank_work && !afbc_rewrite_always && cache->valid &&
		   cache->width == src_w && cache->height == src_h &&
		   cache->format == format->format && cache->ctl == ctl &&
		   cache->crop_x == (state->src.x1 >> 16) &&
		   cache->crop_y == (state->src.y1 >> 16);

	if (latch_ok) {
		sun50i_afbc_latch_arm(layer, base, dma_addr);
	} else if (afbc_wait_vblank && !afbc_vblank_work && state->crtc) {
		drm_crtc_wait_one_vblank(state->crtc);
	}

	if (afbc_vblank_work && state->crtc && !latch_ok) {
		struct sun50i_afbc_vbwork *vb = cache->vbwork;

		if (!vb) {
			cache->layer = layer;
			vb = devm_kzalloc(regmap_get_device(layer->regs),
					  sizeof(*vb), GFP_KERNEL);
			if (!vb)
				return;
			vb->cache = cache;
			cache->vbwork = vb;
			drm_vblank_work_init(&vb->work, state->crtc,
					     sun50i_afbc_vblank_program);
		}
		cache->pending_addr = dma_addr;
		cache->pending = true;
		drm_vblank_work_schedule(&vb->work, 0, false);
	} else if (!latch_ok) {
		regmap_write(layer->regs, SUN50I_FBD_LADDR(base),
			     lower_32_bits(dma_addr));
		regmap_write(layer->regs, SUN50I_FBD_HADDR(base),
			     upper_32_bits(dma_addr));
	}

	rewrite = afbc_rewrite_always || !cache->valid || cache->width != src_w ||
		  cache->height != src_h || cache->format != format->format ||
		  cache->ctl != ctl ||
		  cache->crop_x != (state->src.x1 >> 16) ||
		  cache->crop_y != (state->src.y1 >> 16);

	if (rewrite) {
		/* Ordre canonique de decompression des blocs, comme la version 2026. */
		if (afbc_fmt_seq && !afbc_vendor_align)
			regmap_write(layer->regs, SUN50I_FBD_FMT_SEQ(base),
				     afbc_fmt_seq);

		val = SUN50I_FBD_SIZE_HEIGHT(src_h);
		val |= SUN50I_FBD_SIZE_WIDTH(src_w);
		regmap_write(layer->regs, SUN50I_FBD_SIZE(base), val);

		val = SUN50I_FBD_BLK_SIZE_HEIGHT(afbc_vendor_align ?
			      DIV_ROUND_UP(src_h + 4, 16) : DIV_ROUND_UP(src_h, 16));
		val |= SUN50I_FBD_BLK_SIZE_WIDTH(DIV_ROUND_UP(src_w, 16));
		regmap_write(layer->regs, SUN50I_FBD_BLK_SIZE(base), val);

		val = SUN50I_FBD_SRC_CROP_TOP(0);
		val |= SUN50I_FBD_SRC_CROP_LEFT(0);
		regmap_write(layer->regs, SUN50I_FBD_SRC_CROP(base), val);

		val = SUN50I_FBD_LAY_CROP_TOP(state->src.y1 >> 16);
		val |= SUN50I_FBD_LAY_CROP_LEFT(state->src.x1 >> 16);
		regmap_write(layer->regs, SUN50I_FBD_LAY_CROP(base), val);

		/*
		 * Default color is always set to white, in colorspace and bitness
		 * that corresponds to used format. If it is actually used or not
		 * depends on AFBC buffer. At least in Cedrus it can be turned on
		 * or off.
		 * NOTE: G and B channels are off by 1 (up). It's unclear if this
		 * is because HW need such value or it is due to good enough code
		 * in vendor driver and HW clips the value anyway.
		 */
		def_color0 = 0;
		def_color1 = 0;

		val = 0;
		switch (format->format) {
		case DRM_FORMAT_YUYV:
		case DRM_FORMAT_YUV420_10BIT:
			val |= SUN50I_FBD_FMT_SBS1(2);
			val |= SUN50I_FBD_FMT_SBS0(1);
			break;
		case DRM_FORMAT_Y210:
			val |= SUN50I_FBD_FMT_SBS1(3);
			val |= SUN50I_FBD_FMT_SBS0(2);
			break;
		default:
			val |= SUN50I_FBD_FMT_SBS1(1);
			val |= SUN50I_FBD_FMT_SBS0(1);
			break;
	}
	switch (format->format) {
	case DRM_FORMAT_RGBA8888:
		val |= SUN50I_FBD_FMT_YUV_TRAN;
		val |= SUN50I_FBD_FMT_IN_FMT(SUN50I_AFBC_RGBA_8888);
		def_color0 = SUN50I_FBD_DEFAULT_COLOR0_ALPHA(255) |
			     SUN50I_FBD_DEFAULT_COLOR0_YR(255);
		def_color1 = SUN50I_FBD_DEFAULT_COLOR1_UG(256) |
			     SUN50I_FBD_DEFAULT_COLOR1_VB(256);
		break;
	case DRM_FORMAT_RGB888:
		val |= SUN50I_FBD_FMT_YUV_TRAN;
		val |= SUN50I_FBD_FMT_IN_FMT(SUN50I_AFBC_RGB_888);
		def_color0 = SUN50I_FBD_DEFAULT_COLOR0_ALPHA(0) |
			     SUN50I_FBD_DEFAULT_COLOR0_YR(255);
		def_color1 = SUN50I_FBD_DEFAULT_COLOR1_UG(256) |
			     SUN50I_FBD_DEFAULT_COLOR1_VB(256);
		break;
	case DRM_FORMAT_RGB565:
		val |= SUN50I_FBD_FMT_YUV_TRAN;
		val |= SUN50I_FBD_FMT_IN_FMT(SUN50I_AFBC_RGB_565);
		def_color0 = SUN50I_FBD_DEFAULT_COLOR0_ALPHA(0) |
			     SUN50I_FBD_DEFAULT_COLOR0_YR(31);
		def_color1 = SUN50I_FBD_DEFAULT_COLOR1_UG(64) |
			     SUN50I_FBD_DEFAULT_COLOR1_VB(32);
		break;
	case DRM_FORMAT_RGBA4444:
		val |= SUN50I_FBD_FMT_YUV_TRAN;
		val |= SUN50I_FBD_FMT_IN_FMT(SUN50I_AFBC_RGBA_4444);
		def_color0 = SUN50I_FBD_DEFAULT_COLOR0_ALPHA(15) |
			     SUN50I_FBD_DEFAULT_COLOR0_YR(15);
		def_color1 = SUN50I_FBD_DEFAULT_COLOR1_UG(16) |
			     SUN50I_FBD_DEFAULT_COLOR1_VB(16);
		break;
	case DRM_FORMAT_RGBA5551:
		val |= SUN50I_FBD_FMT_YUV_TRAN;
		val |= SUN50I_FBD_FMT_IN_FMT(SUN50I_AFBC_RGBA_5551);
		def_color0 = SUN50I_FBD_DEFAULT_COLOR0_ALPHA(1) |
			     SUN50I_FBD_DEFAULT_COLOR0_YR(31);
		def_color1 = SUN50I_FBD_DEFAULT_COLOR1_UG(32) |
			     SUN50I_FBD_DEFAULT_COLOR1_VB(32);
		break;
	case DRM_FORMAT_RGBA1010102:
		val |= SUN50I_FBD_FMT_YUV_TRAN;
		val |= SUN50I_FBD_FMT_IN_FMT(SUN50I_AFBC_RGBA1010102);
		def_color0 = SUN50I_FBD_DEFAULT_COLOR0_ALPHA(3) |
			     SUN50I_FBD_DEFAULT_COLOR0_YR(1023);
		def_color1 = SUN50I_FBD_DEFAULT_COLOR1_UG(1024) |
			     SUN50I_FBD_DEFAULT_COLOR1_VB(1024);
		break;
	case DRM_FORMAT_YUV420_8BIT:
		val |= SUN50I_FBD_FMT_IN_FMT(SUN50I_AFBC_YUV420);
		def_color0 = SUN50I_FBD_DEFAULT_COLOR0_ALPHA(0) |
			     SUN50I_FBD_DEFAULT_COLOR0_YR(255);
		def_color1 = SUN50I_FBD_DEFAULT_COLOR1_UG(128) |
			     SUN50I_FBD_DEFAULT_COLOR1_VB(128);
		break;
	case DRM_FORMAT_YUYV:
		val |= SUN50I_FBD_FMT_IN_FMT(SUN50I_AFBC_YUV422);
		def_color0 = SUN50I_FBD_DEFAULT_COLOR0_ALPHA(0) |
			     SUN50I_FBD_DEFAULT_COLOR0_YR(255);
		def_color1 = SUN50I_FBD_DEFAULT_COLOR1_UG(128) |
			     SUN50I_FBD_DEFAULT_COLOR1_VB(128);
		break;
	case DRM_FORMAT_YUV420_10BIT:
		val |= SUN50I_FBD_FMT_IN_FMT(SUN50I_AFBC_P010);
		def_color0 = SUN50I_FBD_DEFAULT_COLOR0_ALPHA(0) |
			     SUN50I_FBD_DEFAULT_COLOR0_YR(1023);
		def_color1 = SUN50I_FBD_DEFAULT_COLOR1_UG(512) |
			     SUN50I_FBD_DEFAULT_COLOR1_VB(512);
		break;
	case DRM_FORMAT_Y210:
		val |= SUN50I_FBD_FMT_IN_FMT(SUN50I_AFBC_P210);
		def_color0 = SUN50I_FBD_DEFAULT_COLOR0_ALPHA(0) |
			     SUN50I_FBD_DEFAULT_COLOR0_YR(1023);
		def_color1 = SUN50I_FBD_DEFAULT_COLOR1_UG(512) |
			     SUN50I_FBD_DEFAULT_COLOR1_VB(512);
		break;
	}
	/*
	 * Surcharges de diagnostic : le BSP derive SBS et format d'entree de
	 * l'en-tete AFBC du tampon (de_fbd_get_info, de_fbd_atw.c), pas du
	 * fourcc DRM. Elles permettent de balayer les combinaisons sur banc
	 * sans reconstruire le noyau.
	 */
	if (afbc_sbs >= 0) {
		val &= ~(SUN50I_FBD_FMT_SBS0(3) | SUN50I_FBD_FMT_SBS1(3));
		val |= SUN50I_FBD_FMT_SBS0(afbc_sbs & 0x3);
		val |= SUN50I_FBD_FMT_SBS1((afbc_sbs >> 2) & 0x3);
	}
	if (afbc_in_fmt >= 0) {
		val &= ~SUN50I_FBD_FMT_IN_FMT(0x7f);
		val |= SUN50I_FBD_FMT_IN_FMT(afbc_in_fmt & 0x7f);
	}
	fmt_val = val;
	regmap_write(layer->regs, SUN50I_FBD_FMT(base), val);

	if (afbc_vendor_align && !afbc_ovl_src) {
		ovl_w = drm_rect_width(&state->dst);
		ovl_h = drm_rect_height(&state->dst);
	} else {
		ovl_w = src_w;
		ovl_h = src_h;
	}
	val = SUN50I_FBD_OVL_SIZE_HEIGHT(ovl_h);
	val |= SUN50I_FBD_OVL_SIZE_WIDTH(ovl_w);
	regmap_write(layer->regs, SUN50I_FBD_OVL_SIZE(base), val);

	val = SUN50I_FBD_OVL_COOR_Y(0);
	val |= SUN50I_FBD_OVL_COOR_X(0);
	regmap_write(layer->regs, SUN50I_FBD_OVL_COOR(base), val);

	regmap_write(layer->regs, SUN50I_FBD_OVL_BG_COLOR(base), afbc_bg_color);
	if (afbc_vendor_align) {
		switch (format->format) {
		case DRM_FORMAT_YUV420_10BIT:
		case DRM_FORMAT_Y210:
			def_color0 = 0x000003ff;
			def_color1 = 0x03ff03ff;
			break;
		case DRM_FORMAT_YUYV:
		case DRM_FORMAT_YUV420_8BIT:
			def_color0 = 0x000000ff;
			def_color1 = 0x00ff00ff;
			break;
		}
	}
	/*
	 * COLOR0/COLOR1 du BSP : (1 << profondeur) - 1 par composante, relus
	 * dans l'en-tete AFBC. Ne differe de la table du 6.12 que pour les
	 * formats RGB, ou G et B sont declares sur un bit de plus.
	 */
	if (afbc_color_bsp) {
		u32 depth[4];

		sun50i_afbc_component_depths(format->format, depth);
		def_color0 = ((1U << depth[0]) - 1) |
			     (((1U << depth[3]) - 1) << 16);
		def_color1 = ((1U << depth[2]) - 1) |
			     (((1U << depth[1]) - 1) << 16);
	}
	regmap_write(layer->regs, SUN50I_FBD_DEFAULT_COLOR0(base), def_color0);
	regmap_write(layer->regs, SUN50I_FBD_DEFAULT_COLOR1(base), def_color1);

	regmap_write(layer->regs, SUN50I_FBD_CTL(base), ctl);

	DRM_DEBUG_DRIVER("FBD %ux%u ovl %ux%u fmt 0x%03x c0 0x%08x c1 0x%08x ctl 0x%08x\n",
			 src_w, src_h, ovl_w, ovl_h, fmt_val,
			 def_color0, def_color1, ctl);

	cache->width = src_w;
	cache->height = src_h;
	cache->format = format->format;
	cache->ctl = ctl;
	cache->crop_x = state->src.x1 >> 16;
	cache->crop_y = state->src.y1 >> 16;
	cache->valid = true;
	}

}

void sun50i_afbc_disable(struct sun8i_layer *layer)
{
	u32 base = sun50i_afbc_get_base(layer);

	sun50i_afbc_latch_disarm();

	if (layer->afbc_cache.vbwork)
		drm_vblank_work_cancel_sync(
			&((struct sun50i_afbc_vbwork *)layer->afbc_cache.vbwork)->work);
	layer->afbc_cache.pending = false;

	regmap_write(layer->regs, SUN50I_FBD_CTL(base), 0);
	layer->afbc_cache.valid = false;
}
