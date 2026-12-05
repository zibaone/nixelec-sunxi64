# ATW du DE33 : où sont générés les coefficients, et pourquoi ce n'est pas le scaler de l'AFBC

> **État au 2026-12-05.** Réponse au brief `BRIEF-afbc-scaler-de33.md`. Le
> verdict est : **piste A écartée**, avec une piste C moins chère à tester
> avant de tomber sur la piste B. Les preuves sont des fichiers ou des
> recherches reproductibles, pas des suppositions.

## 1. Réponse courte

1. Les coefficients de l'ATW ne sont générés **nulle part dans le noyau** :
   le pilote constructeur se contente de convertir un `dma_buf` fourni par
   l'espace utilisateur en adresse physique, puis de l'écrire dans
   `atw_coeff_laddr/haddr`.
2. Aucun générateur n'est public. Les 285 occurrences de `cof_fd` indexées
   par GitHub sont des en-têtes et des pilotes, plus quelques copies
   d'en-tête hors noyau et des homonymes Fortran (`libcof` de Starlink) ;
   aucune n'écrit la table. L'arbre AOSP d'Allwinner
   (`YAJATapps/android_hardware_aw`, `display/`, branche `omni-12.1`) ne
   contient pas une seule occurrence de `atw`.
3. Le seul document public qui décrive la table est le brevet Allwinner
   **US10777014B2** : coefficients d'homographie `a..h` + `β` par bloc,
   mappage arrière, interpolation bilinéaire. C'est exploitable pour
   *reconstruire* un générateur, mais rien ne prouve que le format du DE33
   soit identique.
4. Surtout : **le BSP n'utilise pas l'ATW pour mettre à l'échelle**. L'ATW
   n'est activée que si l'utilisateur pose `atw.used` (VR, keystone) ; sa
   sortie est exprimée dans l'espace source, et c'est le **VSU** qui fait
   l'échelle, y compris quand la couche est AFBC. La panne « AFBC + échelle »
   est donc plus probablement une erreur de notre pilote dans les registres
   du FBD qu'un manque d'ATW.

## 2. Où sont générés les coefficients

### 2.1 Côté noyau : un dma-buf, rien de plus

L'UAPI (`references/de33-bsp/sunxi_display2.h:400-414`) décrit le champ
`cof_fd` comme « dma_buf fd for the buffer contained coefficient for atw ».
Le pilote DE33 en fait une adresse, sans jamais lire ni écrire son contenu :

```c
/* drivers/video/fbdev/sunxi/disp2/disp/de/disp_manager.c:2166-2183
 * (orangepi-xunlong/linux-orangepi, orange-pi-5.4-sun50iw9) */
item = disp_dma_map(lyr_cfg->config.info.atw.cof_fd);
if (item == NULL) {
        DE_WRN("disp dma map for atw coef fail!\n");
        lyr_cfg->config.info.atw.used = 0;
        continue;
}
lyr_cfg->config.info.atw.cof_addr = item->dma_addr;
```

puis `de_hal.c:683-684` transmet `cof_addr` à `de_atw_set_coeff_laddr()`, et
`de_fbd_atw.c:351-352` l'écrit dans les deux registres d'adresse. Aucune
allocation, aucun calcul, aucune table par défaut : si `cof_fd` est absent ou
invalide, `atw.used` est simplement remis à zéro.

### 2.2 Côté espace utilisateur : absent du public

Recherches faites le 2026-12-05, toutes reproductibles :

| Source | Requête | Résultat |
|---|---|---|
| GitHub code search | `"cof_fd"` | 285 hits : en-têtes UAPI, pilotes, quelques copies hors noyau (FBInk, koreader) et des homonymes Fortran ; aucun écrivain de table |
| GitHub code search | `"disp_atw_info"` | copies d'en-têtes (noyau, U-Boot, RT-Thread), aucun usage ATW |
| Sourcegraph | `cof_fd` | 21 hits : noyau / RT-Thread / FBInk et homonymes Fortran |
| Arbre AOSP | `YAJATapps/android_hardware_aw`, branche `omni-12.1` | 2 687 fichiers, **0** chemin contenant `atw` |
| TinaSDK | `DongshanPI/100ASK_V853-PRO_TinaSDK`, `radxa/allwinner-bsp` | 0 fichier utilisateur ATW |

Le générateur est donc **absent des sources publiques examinées**. Tout
indique une bibliothèque Allwinner non publiée (HAL `libdisplay` / SDK VR),
mais ce n'est pas prouvé : il pourrait vivre dans un binaire, un dépôt non
indexé ou une implémentation indépendante. Le BSP noyau, lui, ne l'exerce
jamais : aucun chemin ne pose `atw.used = 1`.

### 2.3 Le seul document exploitable : le brevet

`US10777014B2` (« Method and apparatus for real-time virtual reality
acceleration », Allwinner, dépôt 2017-09-11, délivré 2020-09-15) décrit
exactement le fonctionnement d'un moteur de warp par blocs :

- découpage du tampon de sortie en `M` lignes × `N` colonnes de blocs ;
- calcul, par bloc, des coordonnées des quatre coins dans l'image d'entrée
  (anti-distorsion + anti-dispersion + ATW), puis des coefficients
  bidimensionnels `a, b, c, d, e, f, g, h` ;
- mappage arrière, pixel de sortie `(i, j)` → pixel d'entrée :

      x = (a*i + b*j + c) / q
      y = (d*i + e*j + f) / q
      q = g*i + h*j + β

- interpolation bilinéaire (ou bicubique) sur les quatre pixels voisins ;
- stockage, par bloc : `8 × 32 bits` pour R, puis G, puis B, puis `β`
  (seuls trois mots utilisés, le reste est du remplissage d'alignement),
  blocs stockés en ordre de balayage.

C'est une **homographie par bloc**, pas une table FIR par ratio : la
conclusion du brief (« probablement une table FIR par ratio ») est donc
infirmée. Pour une simple mise à l'échelle 2×, les coefficients sont
triviaux : `a = src_w/dst_w`, `e = src_h/dst_h`, `c` et `f` à l'origine du
bloc source, `b = d = g = h = 0`, `β = 1`. Le brevet suffit à écrire un
générateur.

Rien ne prouve en revanche que le DE33 utilise ce format exact (voir §5).

## 3. Ce que le BSP fait réellement de l'ATW

### 3.1 L'ATW n'est activée que par l'utilisateur

`de_rtmx.c:1261-1262` compte les couches dont `atw.used` est vrai, et
`de_fbd_atw.c:370` n'appelle `de_atw_v_apply_lay()` que dans ce cas. Aucun
chemin du BSP ne pose `atw.used = 1` pour une vidéo : c'est un contrat
d'application (VR/keystone), pas un mode du pilote.

### 3.2 La sortie de l'ATW est dans l'espace source

C'est le point qui change le verdict. Dans `de_rtmx_chn_calc_size()` :

- `lay_win->width = crop32[i].width` : la largeur de la fenêtre overlay est
  la largeur **source** du crop (`de_rtmx.c:733`) ;
- `lay_win->left` est converti de l'écran vers la source par
  `de_vsu_calc_ovl_coord()` (`de_rtmx.c:727-731`), qui fait
  `src = dst * hstep` ;
- `chn_info->ovl_win = chn_info->ovl_out_win` (`de_rtmx.c:746-748`).

L'ATW programme donc `atw_out_size = ovl_out_win`, c'est-à-dire la même
taille que sa source : elle ne change pas l'échelle. C'est cohérent avec
`de_atw_v3x.c:134-135`, où `out_size == size`.

### 3.3 C'est le VSU qui met à l'échelle, AFBC compris

`de_rtmx_chn_fix_size()` pose `scale_en` dès que `ovl_out_win` diffère de
`scn_win`, puis appelle `de_vsu_calc_scale_para()` et, à l'application,
`de_vsu_set_para()` (`de_rtmx.c:810-836` et `de_rtmx.c:1367-1370`). Le seul
raccourci propre à l'AFBC est que `de_vsu_fix_big_size()` est **sauté**
(`de_rtmx.c:826`), pas le scaler lui-même. Le chemin constructeur
« AFBC + échelle » est donc FBD → VSU, sans ATW.

## 4. Conséquence : l'OVL_SIZE du FBD dans notre pilote

Dans le BSP, `de_fbd_v_apply_lay()` écrit `fbd_ovl_size` depuis
`chn_info->ovl_win` (`de_fbd_atw.c:269-273`), donc depuis l'espace source.
Notre patch écrit la **fenêtre de sortie** :

```c
/* nixelec-spike, patches/kernel/media-7.3-afbc/0001-...patch
 * sun50i_afbc.c, afbc_vendor_align = 1 */
u32 ow = drm_rect_width(&state->dst);
u32 oh = drm_rect_height(&state->dst);
```

En 1:1, `src == dst`, les deux écritures sont identiques : la mesure 4K du
2026-12-05 ne pouvait pas les distinguer. Dès que la vidéo est mise à
l'échelle (1920×1080 → 3840×2160), le FBD est configuré pour une fenêtre de
4K alors que son image fait 1080p, et le VSU, lui, est réglé sur 1080p → 4K
par le mixer. C'est exactement la combinaison qui produit « quasi noir +
sursauts de bruit » : le décompresseur parcourt des blocs au-delà de
l'allocation pendant que le scaler échantillonne ce flux.

Le driver mainline corrobore l'espace source : `sun8i_vi_layer_update_coord()`
écrit `SUN8I_MIXER_CHAN_VI_OVL_SIZE` avec `insize`, la taille **source**
(`sun8i_vi_layer.c:119-123`). Le FBD devrait refléter le même espace, pas la
fenêtre d'écran.

C'est une hypothèse, pas une preuve : elle explique le symptôme et elle est
peu coûteuse à tester.

## 5. Verdict sur la piste A

**Écartée**, pour trois raisons indépendantes :

1. **Pas de générateur public** : il faudrait écrire la table nous-mêmes à
   partir d'un brevet, sans confirmation du format DE33 (largeur des
   coefficients, `atw_data_bit` — appelé `shift` dans `de_atw_v3x.c:138-161`
   — et gestion du 4:2:0 10 bits non documentés).
2. **L'ATW n'est pas le chemin constructeur de l'échelle** : sa sortie est
   en espace source (§3.2). L'utiliser comme scaler serait un détournement,
   pas une reconstruction.
3. **Coût de validation** : un build noyau par essai (60-95 min par la CI
   seulement) et un verdict visuel obligatoire, pour un bloc dont on ne
   connaît pas la sémantique exacte.

Ce qui reste vrai du brief : les formules de `de_atw_v_apply_lay` et le fait
que v350/v7 mainline n'implémentent pas l'ATW.

### 5.1 Arbitrage externe (2026-12-05)

Un second agent a arbitré sur pièces, sans accès aux dépôts. Verdict : C
nettement mieux étayée que A, A insuffisamment étayée, et « ne pas investir
dans le générateur ATW avant d'avoir testé OVL_SIZE ».

Points acceptés et intégrés :

- « générateur propriétaire » était une inférence, pas une preuve (§2.2
  reformulé) ;
- le brevet n'est pas une spécification du DE33 (déjà dit §2.3) ;
- `vendor_align` change quatre réglages : le test doit isoler `ovl_src` seul,
  puis BLK_SIZE/COLOR/FMT_SEQ si `ovl_src` ne suffit pas ;
- vérifier à la lecture que l'ATW est inactive et que le VSU reste actif
  pendant l'essai.

Point **rejeté** : l'arbitre laisse ouverte l'hypothèse « les coefficients
pourraient encoder le facteur 2 ». Si `atw_out_size` est la taille de la
sortie, un agrandissement 2× exigerait 3840 en sortie ; des coefficients qui
échantillonnent hors de cette fenêtre contrediraient le registre. Sans le
manuel on ne ferme pas la porte à 100 %, mais elle est incohérente avec la
sémantique du nom.

Point qu'il a **manqué**, et qui renforce C : en P010 le VSU est déjà actif
en 1:1. Le format est sous-échantillonné, donc `scale_en=1` même quand
`ovl_out_win == scn_win` (`de_rtmx.c:809-816` ; côté mainline,
`insize != outsize || subsampled` dans `sun8i_vi_layer.c`). Or le 4K 1:1 AFBC
est propre : la chaîne FBD → VSU fonctionne déjà dans le cas validé. La seule
différence en 1080p→4K est la géométrie, pas la présence du VSU.

## 6. Piste C : corriger l'OVL_SIZE du FBD (un build)

Le test le moins cher, et celui qui a le plus de chances de fermer le sujet :
séparer `OVL_SIZE` du reste de `vendor_align`, derrière un paramètre de
module, et laisser le VSU faire l'échelle comme le BSP.

```c
static bool afbc_ovl_src;                       /* defaut : 0, 1:1 inchange */
module_param_named(ovl_src, afbc_ovl_src, bool, 0644);

/* la valeur entre dans la cle de reecriture, pour un basculement a chaud */
(afbc_vendor_align ? 0x80000000u : 0) | (afbc_ovl_src ? 0x40000000u : 0)

if (afbc_vendor_align && !afbc_ovl_src) {
        ow = drm_rect_width(&state->dst);
        oh = drm_rect_height(&state->dst);
} else {
        ow = drm_rect_width(&state->src) >> 16;
        oh = drm_rect_height(&state->src) >> 16;
}
```

Procédure de banc (Zero 3 `10.42.0.65`, mode 3840×2160@30, AFBC actif) :

1. CI : `gh workflow run ci.yml --ref spike/h618-7.3-4k -f media-kernel=true`,
   puis basculer le banc sur la cible `orangepizero3-media-afbc` avec la
   procédure de bascule habituelle ; vérifier `uname -a` avant tout verdict.
2. Non-régression 1:1 : le clip 4K10 AFBC doit rester propre, paramètre à 0.
3. Test : clip 1080p10 AFBC, `V4L2_REQUEST_AFBC=1`, en 4K. Paramètre à 0 →
   défaut attendu (noir + bruit). Puis
   `echo 1 > /sys/module/sun8i_mixer/parameters/ovl_src` (relevé sur le
   banc : le pilote DRM est le module `sun8i_mixer`, qui porte déjà
   `vendor_align`, `wait_vblank`, `rewrite_always` et `fmt_seq`), et
   rejouer **sans changer de stream** : si l'image devient nette et stable,
   la cause est établie.
4. Contrôle : `dmesg` sans défaut IOMMU, IRQ `video-codec` au débit attendu,
   et lecture animée (pas seulement une image figée).
5. Si c'est concluant : garder `ovl_src=1` par défaut pour les couches
   scalées, puis retirer `0012-drmprime-afbc-sans-scaler.patch` côté Kodi.

Test sans rebuild, avec le noyau déjà sur le banc : `vendor_align` y est
exposé. Le passer à 0 bascule OVL_SIZE dans l'espace source, mais change
aussi BLK_SIZE (+0 rangée), COLOR et FMT_SEQ. Si le 1080p AFBC mis à
l'échelle devient propre dans cette configuration, l'hypothèse est
confirmée (ou l'un des trois autres réglages l'est) ; le noyau `ovl_src`
isole ensuite lequel. Si l'image reste mauvaise, OVL_SIZE n'est pas la
cause et la piste B redevient le repli.

## 7. Piste B : cadrage si C échoue

Le choix du format de capture est fait **à l'ouverture du décodeur**, dans
FFmpeg, pas dans Kodi :

- `v4l2_request_select_capture_format()`
  (`nix-v4l2-request/pkgs/ffmpeg-v4l2request/patches/0001-...patch:955-1010`)
  énumère les formats du device cedrus et choisit l'AFBC seulement si
  `V4L2_REQUEST_AFBC` est posé ; le driver expose bien les deux formats sur
  le même device (linéaire et AFBC).
- Kodi ne peut donc pas décider « par flux » aujourd'hui : la variable est
  globale et lue avant que le renderer ne connaisse la fenêtre.

Pour un choix par flux, il faut :

1. côté FFmpeg, remplacer la variable d'environnement par une option du
   hwaccel (AVOption ou propriété du `AVHWDeviceContext`) ;
2. côté Kodi, décider dans `CDVDVideoCodecDRMPRIME::Open()` (dimensions
   vidéo connues) en comparant à la taille du mode d'affichage
   (`CWinSystemBase::GetWidth/Height`), et poser l'option avant
   `avcodec_open2()` ;
3. garder `RendererDRMPRIME::Create()` (patch `0012`) comme filet : refuser
   un buffer AFBC dont la taille diffère de la fenêtre, au cas où.

Critère : AFBC seulement si `video_w == mode_w && video_h == mode_h` ;
linéaire P010 sinon. C'est le comportement actuel du patch `0012`, mais
déplacé au bon endroit pour que le décodeur produise directement le bon
format, au lieu de décoder en AFBC puis de renvoyer au GLES.

## 8. Sources

- `references/de33-bsp/` : copies de travail **non versionnées** de
  `de_fbd_atw.c`, `de_rtmx.c`, `de_atw_v3x.c`, `sunxi_display2.h` (les
  lignes citées renvoient à ces copies).
- BSP DE33 : `orangepi-xunlong/linux-orangepi`, branche
  `orange-pi-5.4-sun50iw9`, `drivers/video/fbdev/sunxi/disp2/disp/de/`
  (`disp_manager.c:2166`, `de_hal.c:683`, `de_vsu.c:169-211,375-387`).
- Brevet : <https://patents.google.com/patent/US10777014B2/en>.
- Notre pilote : `nixelec-spike`,
  `patches/kernel/media-7.3-afbc/0001-drm-sun4i-de3-implement-afbc.patch`.
- Kodi : `nix-v4l2-request`,
  `pkgs/kodi/patches/0012-drmprime-afbc-sans-scaler.patch`.
- FFmpeg : `nix-v4l2-request`,
  `pkgs/ffmpeg-v4l2request/patches/0001-v4l2-request-ffmpeg-6.1.6.patch`.
