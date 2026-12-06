# Brief — AFBC + mise à l'échelle sur DE33 (H616/H618)

## Objectif

Sur OrangePi Zero 3 (H618, DE33), rendre le **10 bits utilisable quand la vidéo
doit être mise à l'échelle** (1080p sur un écran 4K : le cas courant du kiosque),
en passant par le matériel — **sans GPU, sans CPU, sans bande passante en plus**.

Ordre de travail : **piste A d'abord** (optimal), **piste B en repli** documenté
si A s'enlise. Ne pas mener les deux en parallèle : B devient du code mort dès
qu'A fonctionne.

## Contexte

Noyau 7.3.6 + série Armbian (743 patchs) + 46 patchs média, dont notre
implémentation AFBC du DE33 dans `drivers/gpu/drm/sun4i/sun50i_afbc.c`
(patch `patches/kernel/media-7.3-afbc/0001-drm-sun4i-de3-implement-afbc.patch`).
Les tampons AFBC sont produits par cedrus / v4l2-request (`V4L2_REQUEST_AFBC=1`
côté Kodi), en P010 (fmt 0x30, sbs [1,2]). Écran 4K Samsung en HDMI 1.4, mode
3840x2160@30 (VIC 93/94/95/98-100 seulement).

Branche `spike/h618-7.3-4k` sur `zibaone/nixelec-sunxi64`, worktree
`/home/meh/src/worktrees/h618-4k-20261129/nixelec-spike`.

## État au départ (mesuré et validé visuellement, 2026-12-05)

Ce qui marche :
- **4K 1:1**, P010 AFBC : image propre avec les défauts du pilote
  `vendor_align=1`, `wait_vblank=1`, `rewrite_always=0`.
- Le décodeur tient la cadence (30 fps pour un clip 30 fps).
- **1080p linéaire P010** (scaler VI) : net et stable jusqu'à 2560 de large.

Ce qui ne marche pas :
- **1080p AFBC mis à l'échelle** vers 3840x2160 : *mesure invalide*. Le test du
  2026-12-05 n'a jamais atteint le plan AFBC — la règle ajoutée au patch Kodi
  0012 testait le format contre `DRM_FORMAT_P010`, alors que les tampons AFBC
  10 bits portent le fourcc `'YU10'` (0x30315559). En 1:1 la règle ne
  s'appliquait pas (tailles égales) ; hors 1:1 elle renvoyait tout au GLES, qui
  ne rend pas ce format. Le patch 0012 est retiré, le test reste à refaire.
- Le repli GLES ne rend pas le 10 bits dans cette build Kodi
  (`CBaseRenderer::GetShaderFormat - unsupported format 179`) → écran noir.
  Et le GPU tient déjà 81 % d'un cœur en 4K **8 bits** : ce n'est pas un chemin.
- **1080p 10 bits AFBC sur le plan** (patch Kodi 0012 retire, noyau a jour) :
  le plan est enfin utilise (`fbYU10=1`, `CTL=ff000015`, `OVL_SIZE` 1919x1079,
  `BLK_SIZE` 68x120, format `0x00090030`). Verdict visuel : **image verte**.
  Vert = luminance presente, chrominance perdue : le defaut est dans la chaine
  AFBC -> scaler -> blender, pas dans le decompresseur (le 1:1 reste correct).
  Test en cours de validation : meme clip en **8 bits** (`YU08`, `0x0005002a`).
- **8 bits mis a l'echelle (1080p -> 4K, AFBC)** : image correcte, mais bruit
  rare **sur le rouge** (chrominance V) et debit decodeur a **22 IRQ/s pour
  30 fps** (~8 images/s perdues). Le 1:1 en 10 bits tient 29/s : c'est donc le
  chemin AFBC -> scaler qui coute et qui abime la chroma.
  Convergence avec le cas 10 bits : la chrominance se perd dans le tronçon
  AFBC -> VSU -> blender, legerement en 8 bits (V), totalement en 10 bits
  (image verte). Une seule cause, deux degres de gravite.
  Formats compares : 8 bits `0x0005002a` (`YU08`), 10 bits `0x00090030` (`YU10`).
- **`ovl_src` sans effet mesurable** : avec `vendor_align=1`, `ovl_src=0` et
  `ovl_src=1` donnent tous deux 1919x1079. Soit `state->dst` vaut deja la
  taille source pour une video mise a l'echelle, soit le parametre n'atteint
  pas la branche (`0001-...afbc.patch:480`). A trancher.
- **Piste n° 1 à éprouver** : `OVL_SIZE` écrit en espace destination alors que
  le BSP l'écrit en espace source (`de_rtmx.c:733-748` : `lay_win` vient de
  `crop32`, `ovl_win` en dérive). Paramètre de module `ovl_src` ajouté pour
  isoler ce point (`71aa590`).

Cause du défaut 4K 1:1 déjà corrigée (ne pas y revenir) : le bloc FBD
(base + 0x5000) n'est pas couvert par le double-buffering du mixer ; programmé
en pleine trame, l'adresse de balayage bascule au milieu de l'image.

## Piste A — le scaler ATW du bloc FBD (cible)

Ce qui est **déjà établi** (ne pas le re-chercher) :

1. Registres et formules, dans le BSP constructeur `de_fbd_atw.c`, fonction
   `de_atw_v_apply_lay` (lignes 300-361) :

       atw_attr     = 0x3 | (mode << 4)
       atw_data_bit = 2 si max(w,h) >= 0x800 ; 3 si > 0x400 ; 4 si > 0x200 ; sinon 8
       atw_blk_step = ((w << 8) / b_col) | (((h << 8) / b_row) << 16)
       atw_out_size = (ovl_w - 1) | ((ovl_h - 1) << 16)
       atw_blk_number = b_col | (b_row << 8)
       atw_coeff_laddr/haddr = adresse d'une table de coefficients

2. « ATW » = *asynchronous time wrap* chez Allwinner, pas « AFBC to window ».

3. Le patch mainline v350 (`ut-slayer/orangepi-4a-mainline`, patch 0043) ne
   contient **aucune** occurrence de `atw_` : mainline n'implémente pas la mise
   à l'échelle AFBC.

4. Dans le DE de génération précédente (`lowlevel_v3x/de_atw.c`),
   `out_size == size` : l'ATW n'y met pas à l'échelle, il ne fait que du
   transform. C'est le v33x qui ajoute la mise à l'échelle.

5. **Le verrou** : les coefficients arrivent par un **dma-buf fourni par
   l'espace utilisateur**. L'UAPI `include/video/sunxi_display2.h` :

       struct disp_atw_info {
           bool used;
           enum disp_atw_mode mode;
           unsigned int b_row, b_col;
           int cof_fd;   /* dma_buf fd for the buffer contained coefficient for atw */
       };

   Ils sont calculés par la bibliothèque DE d'Allwinner, ni dans le BSP noyau
   ni dans le manuel H616.

À faire, dans cet ordre :

1. **Trouver le générateur de coefficients** : `DongshanPI/TinaSDK`, les BSP
   Android Allwinner (`hardware/aw/display`, `libdisplay`), les forks
   `libde`/`disp_hal`. Le contenu est probablement une table FIR par ratio.
2. Si introuvable : reconstruire les tables depuis `de_scaler_table.c` (tables
   FIR du scaler VI) et valider empiriquement sur banc.
3. Implémenter côté noyau : allocation d'un dma-buf de coefficients puis
   programmation des `atw_*` dans `sun50i_afbc.c`, **derrière un paramètre de
   module** pour ne pas casser le 1:1 validé.
4. Mesurer : propreté (verdict visuel obligatoire) et ressources (CPU, débit
   décodeur, température).

**Critère d'abandon** : si la génération des coefficients n'est pas établie
après deux jours de recherche, basculer sur la piste B et l'écrire ici.

## Scalaire : VSU8 contre VSU10 (piste la plus solide au 2026-12-06)

Le BSP a **deux implementations de scaler**, selectionnees par canal
(`priv->vsu_type`, `de_vsu.c:987-1000`) :

- `de_vsu8_set_para` : registres `vsu8_reg`, 3 taps horizontaux / 2 verticaux ;
- `de_vsu10_set_para` : registres `vsu10_reg`, **8 taps horizontaux / 4
  verticaux** (`VSU10_TAP_NUM_HORI 8`, `VSU10_TAP_NUM_VERT 4`), blocs de
  coefficients `VSU10_REG_BLK_COEFF0..5`.

Ce que fait mainline (`sun8i_vi_scaler.c`) : uniquement le jeu VSU8 — tables
`lan3coefftab32_*`, `bicubic8coefftab32_*`, `bicubic4coefftab32`, et aucune
notion de profondeur. La selection des tables depend de `hsub`/`vsub`, jamais
du nombre de bits.

**Hypothese de travail** : le 10 bits mis a l'echelle emprunte un chemin de
coefficients different (VSU10) que le pilote mainline ne programme pas, d'ou
une chroma perdue (image verte) alors que la luminance reste bonne. Le 8 bits
passe par le VSU8, correctement implemente, d'ou une image juste avec un bruit
rare sur V (rouge).

A verifier en premier : ou `vsu_type` est pose (table par SoC / par canal), et
si le canal VI du H616 est VSU8 ou VSU10. Puis, si VSU10 : le jeu de registres
et les 6 blocs de coefficients a implementer.

## Ce qui est elimine, et ou cela laisse la recherche (2026-12-06)

Hypotheses testees et **ecartees** :

1. **ATW / coefficients fournis par l espace utilisateur** : aucune source
   publique du generateur, et surtout `atw.used` n est jamais pose par le noyau
   vendor. Le decompte `atw_` est nul dans la serie mainline v350.
2. **OVL_SIZE dans le mauvais espace** : `ovl_src=1` programme bien la fenetre
   source (`OVL_SIZE` 1919x1079, `BLK_SIZE` 68x120) et l image reste fautive.
   Le parametre est sans effet mesurable cote registre.
3. **Scaler VSU10 absent** : la table `de330_mode0_scaler_type[]` donne VSU10 au
   canal **UI** seulement ; les canaux video sont en **VSU8**, celui que
   mainline implemente.
4. **Sous-echantillonnage faux** : `drm_fourcc.c` declare `YUV420_8BIT` et
   `YUV420_10BIT` en `hsub=2, vsub=2`, identiques.

Fait decisif deja mesure : **un 1080p P010 *lineaire* mis a l echelle en 4K est
net et stable** (mesure du 2026-12-03, jusqu a 2560 de large). Le scaler sait
donc traiter le 10 bits. Le defaut est propre a la **combinaison AFBC 10 bits +
scaler**, c est-a-dire a la sortie du decompresseur FBD vers le VSU.

Comparaison de registres 8 bits / 10 bits, meme clip, meme rapport d echelle :
seul `0x4008` differe hors tables de coefficients (registre adaptatif du bloc
de bruit, non pilote par mainline). Les tables de coefficients, elles,
different — a elucider : soit un `pt_coef` different, soit des tables ecrites
par un autre canal.

Pistes suivantes, dans l ordre :
- comparer, dans `de_fbd_atw.c` du BSP, la configuration du FBD quand le VSU est
  engage (mode « fbd + scale ») avec la notre : champs dependant de la
  profondeur, `COLOR0`/`COLOR1`, SBS, et surtout le format d entree declare au
  canal (px_fmt decompresse contre px_fmt AFBC) ;
- verifier la contrainte de **line buffer** du scaler (`scale_line_buffer_*` dans
  `de_feat`) : en 10 bits elle double, et le BSP la teste avant d activer
  certains modes.

## Audio HDMI du banc (2026-12-06)

Kodi choisissait `sysdefault`, qui resout vers la carte **Codec** (codec
analogique du H616) : `snd_pcm_writei(-5) Input/output error` en boucle, aucune
sortie audible. Les cartes ALSA sont pourtant les bonnes :

    card 0 : sun4i-codec  (H616 Audio Codec)
    card 1 : HDMI

Correction : `audiooutput.audiodevice = ALSA:sysdefault:CARD=HDMI`, appliquee
par le profil du banc (`modules/bench-kodi.nix`, `applySettings`). Verifie sur
banc : `Opened device "sysdefault:CARD=HDMI"`, format `AE_FMT_S24NE4`, PCM
`state: RUNNING`, aucune erreur d ecriture, son entendu.

## Decision retenue (2026-12-06) : AFBC en 1:1 seulement

Puisque le decompresseur est juste, le scaler juste, et que seul le transfert
AFBC -> VSU perd la chroma, l AFBC n est demande que lorsque la taille du flux
coincide avec le mode d affichage. Deux patches dans `nix-v4l2-request` :

- Kodi publie la taille d ecran dans `V4L2_REQUEST_AFBC_MODE` avant d ouvrir le
  decodeur (`0013-drmprime-afbc-1-1-seulement.patch`) ;
- la selection du format de capture FFmpeg ne retient l AFBC que si la taille
  codee egale ce mode (`v4l2_request_afbc_matches_mode`). Variable absente :
  comportement precedent, donc aucun autre usage n est modifie.

Matrice attendue sur le banc, a valider a l oeil :

| Contenu | Chemin | Etat au 2026-12-06 |
|---|---|---|
| 4K 10 bits | AFBC 1:1 | **propre** (verdict visuel) |
| 1080p 10 bits | P010 lineaire + scaler | **propre** (verdict visuel), 29 img/s |
| 1080p 8 bits | lineaire + scaler | **propre** |
| 4K 8 bits | lineaire | **propre** |

Deux corrections ont ete necessaires pour arriver la :

1. **Masques de couleur en 10 bits.** Avec `vendor_align`, le pilote ecrit
   `COLOR0`/`COLOR1` attendus par le BSP (`0x000003ff` et `0x03ff03ff`). Un
   registre reste parfois sur la valeur 8 bits (`0x02000200`) quand la
   configuration complete n est pas reecrite : ces masques remplissent les blocs
   vides du mode sparse, d ou un bruit rare et localise sur la chroma (rouge).
2. **AFBC 8 bits ecarte.** Sur un aplat en mouvement, un rectangle gris devenait
   bruite avec du rose : l AFBC 8 bits a ses propres artefacts et n apporte rien,
   le lineaire 8 bits etant correct. La regle finale est donc :
   `AFBC` si et seulement si `10 bits` **et** `taille == mode`.

## Piste B — capture linéaire quand la vidéo doit être mise à l'échelle (repli)

Déjà validée : le **linéaire P010** passe par le scaler VI et donne une image
nette et stable en 1080p. Coût : ≈190 Mo/s en écriture et autant en lecture à
1080p, soit ~10 % de la DDR du H616, pour zéro point de CPU.

À instruire : v4l2-request expose-t-il les deux formats de capture (AFBC et
linéaire) sur le même device ? Kodi peut-il choisir par flux, à l'ouverture du
décodeur, selon la taille vidéo et le mode d'affichage ? Aujourd'hui le choix
est global, par variable d'environnement.

Nettoyage associé : quand A **ou** B couvre le 10 bits, retirer le patch Kodi
`0012-drmprime-afbc-sans-scaler.patch` (renvoi au GLES hors 1:1).

## Contraintes de travail

- Worktree uniquement. Ne jamais éditer `~/src/nixbian` ni
  `~/src/nixelec-sunxi64`. Aucun push sur `main`.
- **Un seul build noyau à la fois, via la CI** : `gh workflow run ci.yml --ref
  spike/h618-7.3-4k -f media-kernel=true`. Jamais en qemu local (noyau complet
  > 4 h sous émulation). 60 à 95 minutes par cycle.
- Banc : Zero 3 sur `10.42.0.65`, SSH root par clé. H96 #1 et la Zero 3 de
  production sont **interdites**. Aucun déploiement.
- **Le journal ne tranche pas l'image.** Toute conclusion « ça marche » exige un
  verdict visuel. Une image figée peut être propre alors que la lecture animée
  est corrompue : c'est déjà arrivé et ça a coûté une validation erronée.
- Les mires statiques ne suffisent pas (blocs « couleur constante » qui masquent
  les défauts). Utiliser du contenu détaillé **et** une mire d'aplats : les deux
  révèlent des défauts différents.
- Images de test sur la carte, `/var/lib/kodi/` : mandelbrot 4K10 30 fps,
  barres SMPTE 4K10, 1080p10, film 4K24.
- Pièges de mesure : la position se remet à zéro quand le clip boucle, et
  `grep -m1 "fb="` attrape le mauvais plan. Compter les IRQ `video-codec` pour
  le débit réel.

## Ressources déjà rassemblées

Dans ce dépôt, `references/de33-bsp/` :

- `de_fbd_atw.c`, `.h`, `_type.h` — programmation FBD + ATW du DE33 (branche
  `orange-pi-5.4-sun50iw9` de `orangepi-xunlong/linux-orangepi`).
- `de_atw_v3x.c` — ATW du DE précédent (formules sans mise à l'échelle).
- `de_rtmx.c`, `de_rtmx.h` — montre que seul `atw.used` est lu côté noyau.
- `de_scaler_table.h` — tables FIR du scaler VI.
- `sunxi_display2.h` — UAPI, définition de `disp_atw_info`.
- `afbc-v350.patch`, `afbc-v7.patch` — séries mainline (aucune ne fait l'ATW).

## Livrable attendu

1. Une note : où sont générés les coefficients, extraits de code cités
   (fichier + ligne), et si la source est exploitable.
2. Un verdict : piste A faisable ou non, avec le coût réel constaté.
3. Si faisable : un patch noyau derrière un paramètre de module, plus la
   procédure de mesure sur banc.
4. Si A est écartée : le cadrage précis de la piste B (fichiers à toucher dans
   v4l2-request et Kodi, critère de choix du format par flux).
