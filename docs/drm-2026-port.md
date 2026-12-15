# Portage de la pile DRM sunxi 2026 : cartographie à froid

> **État au 2026-12-09.** Étude *desk* : aucun code, aucun build, aucun banc.
> Les résultats ci-dessous sont des `patch --dry-run` et des applications
> cumulées sur une copie de l'arbre. Un hunk qui passe ne prouve pas que le
> code compile, et encore moins qu'il affiche une image.

## 1. Objet

La série Allwinner de LibreELEC (`projects/Allwinner/patches/linux`) porte le
DE33 « fait proprement » : RCQ matérielle, scalers typés, AFBC, writeback
auto-cadencé, négociation de format HDMI. La question est de savoir ce qui,
dans la fenêtre **0200-0259**, est importable sur notre noyau 7.3.6, ce qui
manque réellement à nos deux besoins (scaler DE33, AFBC), et ce que coûterait
le portage.

Cette page est la cartographie demandée par le brief D. Elle ne remplace pas
`docs/4k-phase1.md` §5 (mesure sur 85 patches, tous sous-systèmes) ni
`docs/de33-rcq.md` (RCQ = architecture, pas correctif des blocs 16x16).

## 2. Méthode et provenance

| Élément | Valeur |
|---|---|
| Source | `github.com/LibreELEC/LibreELEC.tv`, branche `master` |
| Révision | `4fff206f24937bb3703028add6ede167b97b7523` (2026-12-09 06:59 UTC) |
| Répertoire | `projects/Allwinner/patches/linux` |
| Fenêtre | 54 fichiers numérotés 0200-0259 |
| Numéros absents | 0204, 0206, 0208, 0210, 0234, 0237 (pas de fichier dans ce répertoire) |
| Empreinte du set | `sha256` des 54 patches triés = `1477a8867b75647e73ebda788084a2faed225ae4cdf40d347b7148fad22bcf88` |
| Outil | GNU patch 2.8 |
| Base de mesure | `/home/meh/src/worktrees/h618-4k-20261129/audit-73` : 7.3.6 + série Armbian (`sun50i_planes.c`, `sun55i_de.c` présents) |
| Contrôle | arbre vanilla 7.3.6 du store `x0mqfl83x328wqndhzibs7y89c96144a-linux-1a03888` |

Deux passes, sur des copies hors dépôt (`scratch/drm2026/`) :

1. **Isolée** — chaque patch seul, `patch -p1 --dry-run --forward --batch`
   sur une copie vierge. C'est ce que le patch ferait s'il était le seul
   importé.
2. **Cumulée** — les patches sont appliqués dans l'ordre dès que le dry-run
   passe, sur une seconde copie. C'est l'import réaliste : un patch peut
   n'être applicable qu'après son prédécesseur.

Statuts : `OK` (tous les hunks passent), `OK*` (passe seulement en cumulé,
donc dépend d'un prédécesseur), `déjà` (tous les hunks sont déjà dans la base),
`partiel` (une partie est déjà là, le reste conflit), `échec` (conflit de
contexte), `dép.` (fichier cible absent, dépendance non satisfaite).

La base `audit-73` est notre 7.3.6 + Armbian, **pas** l'arbre vanilla du
store : elle contient déjà le driver de plans partagés et une partie de la
série DE33. C'est la base pertinente pour un import dans `nixbian`. Le noyau
de banc ajoute en plus notre patch AFBC ; mesurer 0247/0248 sur `audit-73`
sous-estime donc leur conflit (ils recréent `sun50i_afbc.c`, que notre patch
fournit déjà).

## 3. Résultat d'ensemble

| Passe | OK | déjà | partiel | échec | dép. |
|---|---:|---:|---:|---:|---:|
| Isolée | 19 | 6 | 4 | 24 | 1 |
| Cumulée | 25 | 6 | 4 | 19 | 0 |

- **25 patches sur 54** s'appliquent en cumulé, mais **19 conflits** restent,
  et ce sont précisément le cœur RCQ (0223-0229), l'AFBC (0247-0248), le
  scaler (0231) et la négociation HDMI (0257-0259).
- **6 patches sont déjà dans notre base** : 0200-0203, 0209, 0213. Quatre
  autres sont partiellement déjà là (0207, 0211, 0230, 0240) : c'est le signe
  que la base Armbian a déjà pris une partie de la série, mais pas la même
  révision que LibreELEC.
- Le contrôle vanilla donne **27 OK / 25 échecs / 2 dépendances**, avec
  **15 différences** contre notre base. L'applicabilité dépend donc de la
  base : 0200-0213 passent sur vanilla mais sont déjà dans Armbian ; 0216,
  0221 et 0225 passent sur notre base mais pas sur vanilla ; à l'inverse,
  0239 et 0251 passent sur vanilla mais pas sur notre base. Conclusion
  pratique : toute mesure d'import doit se faire sur l'arbre Armbian, pas sur
  le store.
- 5 patches ne s'appliquent qu'après un prédécesseur (0215, 0217, 0219, 0227,
  0238), plus 0253 qui exige le fichier `sun50i_wb.c` créé par 0235. C'est
  la colonne « dépendance » des tables ci-dessous.

## 4. Table patch par patch

### 4.1 Clocks et cœur DE33 (0200-0213)

| # | Sujet | Isolée | Cumulée | Dépendance / note |
|---|---|---|---|---|
| 0200 | clk: de2: fix DE 3.3 definitions | déjà | déjà | 6/6 hunks déjà présents |
| 0201 | clk: de2: export register regmap DE33 | déjà | déjà | 3/3 déjà |
| 0202 | drm/sun4i: DE33 CSC | déjà | déjà | 2 fichiers, 3/3 déjà |
| 0203 | drm/sun4i: vi_layer: limit formats DE33 | déjà | déjà | 4/4 déjà |
| 0205 | drm/sun4i: DE33 shared plane driver | échec | échec | Seul le hunk Makefile échoue ; `sun50i_planes.c/.h` existent déjà. Pas un conflit de code |
| 0207 | drm/sun4i: split plane bindings | partiel | partiel | `sun8i_mixer.c` 21/21 déjà ; `sun8i_mixer.h` 3 hunks en conflit (refactor ultérieur) |
| 0209 | drm/sun4i: H616 TCON TOP | déjà | déjà | 2/2 déjà |
| 0211 | drm/sun4i: H616 TCON TV | partiel | partiel | `sun4i_tcon.c` 3/3 déjà ; `sun4i_tcon.h` 2 hunks en conflit |
| 0212 | drm/sun4i: H616 HDMI PHY | OK | OK | 3 hunks, indépendant |
| 0213 | drm/sun4i: compatible H616 display engine | déjà | déjà | 1/1 déjà |

### 4.2 Scalers, plans et formats (0214-0222, 0231-0233, 0241-0243, 0252, 0254)

| # | Sujet | Isolée | Cumulée | Dépendance / note |
|---|---|---|---|---|
| 0214 | scaler: bulk writes coefficients | OK | OK | 4 hunks |
| 0215 | scaler: refactor coefficient offset | échec | OK* | Dépend de 0214 (2 hunks isolés) |
| 0216 | mixer: YUV scanline limits per channel | OK | OK | 17 hunks ; le gros de la description des scanlines |
| 0217 | mixer: RGB scanline sizes | échec | OK* | Dépend de 0216 ; 15 hunks isolés en conflit d'offsets |
| 0218 | mixer: describe scaler types per channel | échec | échec | **Prérequis de 0231** ; 13/17 hunks en conflit ; remplace `scaler_mask` par `scaler_type[]` sur tous les SoC, H616 compris ; reste 1 hunk dans `sun8i_vi_layer.c` (porte YUV) |
| 0219 | vi scaler: edge detection | échec | OK* | Dépend de 0217/0218 ; 4 hunks isolés |
| 0220 | vi scaler: VSU8 | OK | OK | 2 hunks |
| 0221 | mixer: remove read-modify-write | OK | OK | 2 hunks |
| 0222 | csc: move DE3 enable to mixer | échec | échec | 2/7 hunks ; 1 hunk d'include/contexte dans `sun8i_mixer.c` |
| 0231 | **DE33 plane scalers** | échec | échec | 2/2 hunks : `sun50i_planes.c` (remplit la table `scaler_type` H616, vide après 0218) et `sun8i_vi_layer.c` (retire le TODO YUV). Dépend de 0218/0219/0220. **Set minimal n°2** |
| 0232 | layer alpha for VI without pixel alpha | OK | OK | 1 hunk |
| 0233 | de3: XRGB2101010 | OK | OK | 2 hunks |
| 0241 | DE33 AYUV plane | OK | OK | 3 hunks |
| 0242 | layer alpha for XRGB UI | OK | OK | 1 hunk |
| 0243 | align VI addresses for subsampled formats | échec | échec | 1/1 hunk ; contexte `sun8i_vi_layer.c` ; latent pour NV12 non aligné |
| 0252 | disable planes when CRTC gets disabled | échec | échec | 3/14 hunks ; robustesse de teardown, pas un besoin mesuré |
| 0254 | UI scale mode for packed YUV 4:2:2 | OK | OK | 1 hunk |

### 4.3 Shadows et RCQ (0223-0230)

| # | Sujet | Isolée | Cumulée | Dépendance / note |
|---|---|---|---|---|
| 0223 | register shadow helper | échec | échec | 4/13 hunks ; crée `sun8i_rdma.c/.h`. Le plus proche d'un port direct |
| 0224 | VI planes to register shadows | échec | échec | 4/25 hunks ; dépend de 0223 |
| 0225 | UI planes to register shadows | OK | OK | **Seul patch RCQ qui passe seul** (12 hunks) |
| 0226 | VI processing blocks to shadows | échec | échec | 3/24 hunks ; dépend de 0223 |
| 0227 | UI scalers to shadows | échec | OK* | Dépend de 0225 (3 hunks isolés) |
| 0228 | drop layer regmap plumbing | échec | échec | 3/13 hunks ; dépend de 0223 |
| 0229 | **hardware RCQ submission DE33** | échec | échec | 16/33 hunks + 4 fichiers absents ; dépend de 0223-0228. 446+/101- |
| 0230 | drop mixer regmaps | partiel | partiel | `sun8i_csc.h` et `sun8i_mixer.c` déjà (6/6) ; `sun8i_mixer.h` 1 hunk en conflit |

### 4.4 Writeback (0235-0238, 0240, 0253)

| # | Sujet | Isolée | Cumulée | Dépendance / note |
|---|---|---|---|---|
| 0235 | DE3 writeback support | OK | OK | 6 hunks, crée `sun50i_wb.c` |
| 0236 | arm64: dts: h6 writeback | OK | OK | 2 hunks |
| 0238 | clk: de2: H616 writeback routing | échec | OK* | Dépend de 0235 (`sun50i_wb.c`) ; 24 hunks |
| 0240 | share DE33 DMA address space | partiel | partiel | Dépend de 0235 ; `sun50i_planes.c` déjà, `sun8i_mixer.c` 1 hunk en conflit |
| 0253 | self-timed DE33 writeback | dép. | OK* | Dépend de 0235 ; 15 hunks |

### 4.5 IOMMU (0239, 0255)

| # | Sujet | Isolée | Cumulée | Dépendance / note |
|---|---|---|---|---|
| 0239 | iommu: DRAM above 4 GiB | échec | échec | 2/2 hunks ; notre `sun50i-iommu.c` diffère (base Armbian) ; sans objet sur 4 Go |
| 0255 | iommu: rate-limit page faults | OK | OK | 1 hunk ; utile contre le spam de logs |

### 4.6 AFBC (0244-0250)

| # | Sujet | Isolée | Cumulée | Dépendance / note |
|---|---|---|---|---|
| 0244 | drm/gem: validate AFBC fb size | OK | OK | 3 hunks ; validation générique |
| 0245 | drm/gem: effective Y210 bpp for AFBC | OK | OK | 1 hunk |
| 0246 | allocate AFBC framebuffer metadata | OK | OK | 1 fichier, 39+/1- ; utilise `drm_afbc_framebuffer`, présent en 7.3.6 |
| 0247 | AFBC decompressor registers | échec | échec | 2/6 hunks ; **inclut `sun8i_rdma.h`** et `sun8i_rdma_write()` : dépend de 0223-0229. Recrée `sun50i_afbc.c/.h` |
| 0248 | AFBC support to VI planes | échec | échec | 2/18 hunks ; utilise `layer->layer_rdma` et `sun8i_rdma_write()` : dépend de 0223-0230 |
| 0249 | enable AFBC on H6 | OK | OK | 1 hunk ; H6 seulement, aucun intérêt H616 |
| 0250 | enable AFBC on H616 | échec | échec | 1/1 hunk ; une ligne `.afbc_mask = BIT(0)` ; le contexte attend le bloc `scaler_type` de 0231. **Déjà couvert par notre patch** |

### 4.7 Flip et CRTC (0251)

| # | Sujet | Isolée | Cumulée | Dépendance / note |
|---|---|---|---|---|
| 0251 | page flips without TCON vblank | échec | échec | 2/6 hunks dans `sun4i_tcon.c` (notre TCON H616 diffère) ; passe sur vanilla. **Set minimal n°1, mais voir §5** |

### 4.8 Négociation de format HDMI (0256-0259)

| # | Sujet | Isolée | Cumulée | Dépendance / note |
|---|---|---|---|---|
| 0256 | dw-hdmi: PHY config by TMDS clock | OK | OK | 2 hunks |
| 0257 | dw-hdmi: bus format negotiation | échec | échec | 1/2 hunks ; dépend de 0258 pour la partie format |
| 0258 | track DE output format and encoder | échec | échec | 2/13 hunks ; socle de 0259 |
| 0259 | de3: channel CSC aware of output format | échec | échec | 8/14 hunks ; dépend de 0258. 4K60/YUV444/420, hors banc 4K30 |

## 5. Set minimal pour nos deux besoins

Le tri ci-dessous ne retient que ce qui répond à un besoin mesuré ou à une
dette identifiée. Le reste de la série est de la référence de valeurs.

### 5.1 Flip sans TCON vblank — 0251

| | |
|---|---|
| Taille | 3 fichiers, 27+/18- |
| Applicabilité | 2 hunks de contexte dans `sun4i_tcon.c` ; le reste (CRTC) passe |
| Coût | 1 cycle CI (50-95 min) + bench |
| Ce que ça fait | Déplace `finish_page_flip` du TCON vers le CRTC, laisse l'événement dans l'état quand `no_vblank` est posé, et le conserve sur les commits plane-only/teardown |
| Verdict | **NO-GO comme correctif de nos `flip_done timed out`.** Ces timeouts ont été mesurés avec deux maîtres DRM qui se disputent le CRTC (`docs/4k-phase1.md` §1.3), pas avec un CRTC sans TCON. 0251 ne sert que si on utilise le writeback auto-cadencé (0253) ou un CRTC sans vblank. À garder comme prérequis, pas comme remède |

### 5.2 Scaler DE33 — 0218 + 0231

| | |
|---|---|
| Taille | 0218 : 5 fichiers, 69+/20- ; 0231 : 2 fichiers, 8+/9- |
| Applicabilité | 0218 échoue sur 13/17 hunks isolés, mais 0216/0217/0219/0220 passent déjà en cumulé ; 0231 échoue sur 2/2 hunks parce que 0218 — qui remplace `scaler_mask` par `scaler_type[]` — n'est pas appliqué |
| Coût | 1 cycle CI (50-95 min) + bench |
| Ce que ça apporte | Scalers typés par canal : VSU10 edge-detection sur le canal 0, VSU8 sur 1/2, et scalers UI 6/7/8. Nos `scaler_mask = 0x7` ne couvre que les trois canaux VI et ne distingue pas ED/VSU8 |
| Verdict | **GO si la dette scaler est priorisée.** Ce n'est pas un blocage : le banc mesure NV12/P010 en 1:1 et en agrandissement avec `0x7`. C'est un remplacement propre d'un hack, pas un déblocage |

### 5.3 AFBC metadata et enable — 0246-0250

| Patch | Applicabilité | Ce qu'il apporte | Verdict |
|---|---|---|---|
| 0246 | OK, 1 fichier 39+/1- | Alloue `drm_afbc_framebuffer` et initialise la géométrie de blocs ; validation de taille | **GO conditionnel** : bon marché, mais notre patch AFBC ne consomme pas cette metadata. À prendre si on reprend l'AFBC |
| 0247 | échec 2/6 ; inclut `sun8i_rdma.h` | Décompresseur AFBC stagé via l'abstraction RDMA ; offsets DE3 0x300 / DE33 0x5000 | **NO-GO sans RCQ** : dépend de 0223-0229. C'est une réécriture RDMA de notre `sun50i_afbc.c`, pas un correctif indépendant |
| 0248 | échec 2/18 ; utilise `layer_rdma` | AFBC sur les plans VI, phases fixes luma/chroma, pas de coarse scaling | **NO-GO sans RCQ** ; de plus notre décision est AFBC 1:1, donc les phases de scaling ne sont pas le besoin |
| 0249 | OK | AFBC sur H6 | Sans intérêt H616 |
| 0250 | échec 1/1 | `.afbc_mask = BIT(0)` sur H616 | **Déjà couvert** par notre patch (même sémantique `cfg->afbc_mask & BIT(channel)`) |

Conclusion AFBC : notre patch MMIO couvre déjà les trois points durement
gagnés (base +0x5000, `FMT_SEQ = 0x3210`, `afbc_mask = BIT(0)`). Ce qui manque
de la pile 2026 est **0246** (metadata/validation) et **0248** (phases AFBC),
et 0248 est indissociable de RCQ. Il n'y a donc pas de gain AFBC à importer
0247-0250 sans RCQ.

### 5.4 RCQ — 0223-0230 (optionnel)

| | |
|---|---|
| Taille | 8 patches ; 0223 seul 158+/11-, 0229 seul 446+/101- ; ~1 000 lignes avec les conversions |
| Applicabilité | 0225 seul OK ; 0227 après 0225 ; 0223 4/13 ; 0229 16/33 + 4 fichiers absents |
| Coût | 4 à 8 cycles CI (4-13 h de build) + plusieurs jours de mise au point + bench |
| Ce que ça apporte | File de commandes matérielle, latch atomique, armement au commit, repli CPU. **Architecture, pas le correctif des blocs 16x16** (`docs/de33-rcq.md`) |
| Verdict | **NO-GO maintenant.** Touche tous les plans, donc risque direct sur le NV12 du kiosque ; deux implémentations de file coexistent (v35x et DE33) ; le symptôme mesuré est une course décodeur/affichage, pas l'absence de latch |

## 6. Ce que nos patchs couvrent déjà, et ce qui manque

| Élément | Notre implémentation | Équivalent 2026 | Écart |
|---|---|---|---|
| Base du décompresseur FBD | `sun50i_afbc_get_base()` : DE33 `+0x5000` | 0247 : `SUN50I_AFBC_DE33_OFFSET 0x5000` | **Identique** |
| Ordre de décompression | écrit `SUN50I_FBD_FMT_SEQ = 0x3210` | 0247 : `SUN50I_FBD_FMT_SEQ_CANONICAL 0x3210` | **Identique** |
| Canaux avec décompresseur | `.afbc_mask = BIT(0)` dans les quirks H616, test `cfg->afbc_mask & BIT(channel)` | 0250 + 0247 : même champ, même test | **Identique** |
| Scalers VI | `scaler_mask = 0x7` (canaux 0-2), scaler générique | 0218/0231 : `scaler_type[]` (VI_ED ch0, VI_8 ch1/2, UI 6/7/8) | **Plus grossier** : pas d'edge-detection, pas de scaler UI |
| Metadata AFBC | absente ; framebuffer GEM générique | 0246 : `drm_afbc_framebuffer` + `drm_gem_fb_afbc_init` | **Manque** (validation/taille sparse) |
| Phases AFBC au scaler | absentes ; scaler générique | 0248 : bool `afbc`, phases fixes, pas de coarse scaling | **Manque** ; sans objet en 1:1 |
| RCQ / shadows | absent ; MMIO direct sur DE33 | 0223-0230 | **Manque** (architecture) |
| Désactivation des plans au CRTC off | absente | 0252 | **Manque** (teardown) |
| Alignement des adresses VI | absent | 0243 | **Manque** ; latent pour NV12 non aligné |
| Négociation de format HDMI | absente | 0257-0259 | **Manque** ; 4K60/deep color, hors banc 4K30 |
| Rate-limit IOMMU | absent | 0255 | **Manque** (confort de log) |

## 7. Verdict go/no-go

**Import de la série 0200-0259 : NO-GO.**

- 19 patches sur 54 ne passent toujours pas en cumulé, et ils incluent les
  blocs qui portent la valeur (RCQ, AFBC-RDMA, scaler typé, HDMI).
- 25 patches qui passent ne prouvent rien sur le build : plusieurs passent
  avec offsets ou fuzz (0215, 0217, 0219, 0227, 0238), et un hunk C appliqué
  au mauvais endroit compile parfois en silence.
- Importer, ce serait maintenir deux implémentations du même driver : notre
  AFBC MMIO contre l'AFBC RDMA 2026, notre `scaler_mask` contre
  `scaler_type[]`, le RCQ v35x contre le RCQ DE33. L'historique du projet
  (décalage de page FBD, `+0x4000` contre `+0x5000`) montre que ce mélange
  produit des écritures dans le vide, pas des erreurs franches.

**Port ciblé : GO, mais rien n'est urgent.**

| Chantier | Go/No-go | Pourquoi |
|---|---|---|
| 0218 + 0231 (scaler typé) | **GO** si on veut supprimer la dette `scaler_mask = 0x7` | 1 cycle CI, petit diff, gain de couverture UI/ED ; pas un déblocage |
| 0246 (metadata AFBC) | **GO conditionnel** | 1 fichier, applique proprement ; à prendre seulement si l'AFBC reprend |
| 0247/0248 (AFBC RDMA) | **NO-GO** | Indissociables de 0223-0230 ; réécrivent notre driver |
| 0251 (flip sans TCON) | **NO-GO comme correctif**, GO comme prérequis writeback | Ne vise pas les timeouts mesurés |
| 0223-0230 (RCQ) | **NO-GO** | Architecture, pas le correctif des blocs ; risque NV12 maximal |

Si l'objectif est de corriger les blocs 16x16 du 4K10 AFBC, **aucun patch de
cette fenêtre n'est le correctif** : `docs/de33-rcq.md` a déjà écarté
l'absence de latch par deux mesures. Le temps de CI est mieux dépensé sur la
synchronisation décodeur/affichage que sur l'import.

**Mise à jour 2026-12-09 — le bon socle est upstream, pas la série BSP 2026.**

La recherche amont change la conclusion de « plus tard » : il existe déjà une
voie DE33 upstream, et un décodeur H616 complet en PR Armbian.

- **DE33 mainline** : la v8 de Ryan Walklin (mars 2025, 11 patches) est
  volontairement **RGB seulement** — YUV et AFBC en sont retirés parce que le
  DE33 ajoute RCQ/DMA shadowing et que le timing des écritures YUV n'est pas
  encore réglé. La v2 de Jernej (2026-05-09, 8 patches) ajoute la gestion des
  plans et les bindings ; la suite « remaining patches » du pipeline complet
  est WIP dans `jernejsk/linux-1` (`sun4i-drm-refactor`, dernier commit
  2025-03-16) et n'est pas upstream.
- **H700 / RG40XX V** (`x213212/rg40xxv-mainline`, Linux 7.2) : port working
  tree de 120 fichiers qui fait tourner le DE33-era avec un **flux RDMA
  two-phase**, TCON, HDMI PHY, scalers UI/VI, CSC, IOMMU, et touche les cartes
  H616/H618. C'est la référence la plus proche d'un RCQ DE33 qui marche, mais
  ce n'est pas upstream.
- **Décodeur H616** : la PR Armbian #11321 (SomeComputerGuy, ouverte
  2026-11-10, head `pr2/feat/sunxi-h616-vdec-spec`) reprend le travail Cedrus
  non posté de Jernej (`h616-cedrus`, `h616-mpeg4`, 2026-10) : H.265 Main10,
  VP9 Profile 2, 6K, VC-1, MPEG-4, **AFBC/P010**, offset AFBC dans le compose.
  C'est la base à adopter pour la lane média, à la place de notre série locale.
- **LibreELEC** : `c38576a` (2025-12-15) « Restore DRM AFBC support » est dans
  master ; les patches 0200-0259 mesurés ici sont la variante BSP 2026, pas la
  voie upstream. Le forum LibreELEC confirme que H618 n'est pas supporté
  officiellement (CPU 50-70 % sur les flux HD) — nous sommes en avance sur la
  capacité, pas sur l'intégration upstream.

**Conséquence** : le port D n'est pas « réécrire 2026 » ; c'est **adopter la
série DE33 upstream + le port H700 pour le RCQ/TCON**, et prendre la PR #11321
pour le décodeur. La série BSP 2026 reste une référence de registres, pas la
base de merge.

## 8. Coût réel et risques

Hypothèse de coût : un cycle = build noyau aarch64 en CI (50-95 min) +
installation et mesure sur le banc (15-30 min). Le poste x86 ne construit pas
ce noyau en un temps utile (plus de 4 h sous qemu, cf. `AGENTS.md`).

| Chantier | Cycles | Temps CI | Temps total réaliste |
|---|---:|---|---|
| 0218 + 0231 | 1 | 50-95 min | 1,5-2 h |
| 0246 (avec AFBC) | 1 | 50-95 min | 1,5-2 h |
| 0251 (si writeback) | 1 | 50-95 min | 1,5-2 h |
| 0247/0248 après RCQ | 2-3 | 2-5 h | 1-2 jours |
| 0223-0230 (RCQ) | 4-8 | 4-13 h | plusieurs jours |

Risques, par ordre de gravité :

1. **Régression NV12 / kiosque.** RCQ et 0252 touchent tous les plans. Le
   critère de `de33-rcq.md` est explicite : 4K NV12 identique à aujourd'hui,
   aucun timeout, 1080p/1440p inchangés. Aucun patch de cette fenêtre ne
   fournit cette garantie à lui seul.
2. **Deux implémentations.** 0247/0248 recréent `sun50i_afbc.c` ; notre
   patch existe déjà. 0231 remplace notre `scaler_mask`. Un import partiel
   laisse deux chemins de programmation des mêmes registres.
3. **Négociation HDMI.** 0257-0259 changent le format de sortie et le CSC.
   Le banc est 4K30 HDMI 1.4 ; 4K60 n'est pas prouvé, et une régression de
   négociation peut éteindre l'écran sans erreur DRM.
4. **Dérive de contexte Armbian.** Chaque refresh de la série Armbian casse
   à nouveau les hunks. Les patches 2026 ciblent un driver refactoré ; notre
   7.3.6 descend d'une autre lignée.
5. **Faux positifs du dry-run.** Un `patch` qui passe avec fuzz peut produire
   du C faux. 0215, 0217, 0219, 0227 et 0238 sont dans ce cas.

## 9. Blocages et limites de cette étude

- **Pas de build, pas de banc.** Aucune conclusion de compilation ou
  d'affichage. Les 25 patches « OK » sont des hunks, pas des preuves.
- **Base de mesure approximée.** `audit-73` est 7.3.6 + Armbian, sans notre
  overlay AFBC. Le noyau de banc réel ajoute `sun50i_afbc.c` ; 0247/0248
  entreraient donc en conflit aussi sur ce fichier.
- **Série mouvante.** La mesure est attachée à la révision LibreELEC
  `4fff206…` et à l'empreinte `1477a886…`. Toute mise à jour de la série
  invalide la table.
- **0251 mal nommé pour notre symptôme.** Le patch traite les CRTC sans
  vblank (writeback auto-cadencé). Nos `flip_done timed out` mesurés venaient
  de deux maîtres DRM ; ne pas confondre les deux.
- **Pas de conclusion 4K60.** Le banc est 4K30 HDMI 1.4 ; 0257-0259 sont
  évalués comme du code, pas comme un chemin validé.

## 10. Reproduction

```sh
# patches
git clone --depth 1 https://github.com/LibreELEC/LibreELEC.tv
ls LibreELEC.tv/projects/Allwinner/patches/linux/02[0-5][0-9]-*.patch

# base : 7.3.6 + Armbian, copie hors dépôt
cp -a /home/meh/src/worktrees/h618-4k-20261129/audit-73 base
cp -a base seq

# passe isolée
for p in patches/02*.patch; do
  (cd base && patch -p1 --dry-run --forward --batch < "$p")
done

# passe cumulée : appliquer dès que le dry-run passe
for p in patches/02*.patch; do
  if (cd seq && patch -p1 --dry-run --forward --batch < "$p"); then
    (cd seq && patch -p1 --forward --batch < "$p")
  fi
done
```

Les sorties complètes sont dans
`/home/meh/.hermes/profiles/havenos/cache/scratch/drm2026/` (`results2.json`,
`seq2.json`, `vanilla.json`) ; ce sont des fichiers de travail, pas des
artefacts versionnés.

## 11. Autres implémentations (vérifié 2026-12-09)

| Qui | Quoi | État | Usage pour nous |
|---|---|---|---|
| Ryan Walklin, DE33 v8 (2025-03) | DE33 RGB, refactor mixer/scaler/CSC ; YUV+AFBC retirés | posté, non mergé | socle upstream RGB/planes ; pas AFBC/RCQ |
| Jernej, DE33 v2 (2026-05-09) | planes management, bindings | posté, non mergé | base bindings/planes ; suite WIP |
| `jernejsk/linux-1` `sun4i-drm-refactor` | pipeline complet WIP | dernier commit 2025-03-16 | référence ; à comparer au BSP 2026 |
| `jernejsk/linux-1` `h616-cedrus` / `h616-mpeg4` | Cedrus H616 VP9/H.265 10-bit/6K/VC-1/MPEG-4/AFBC | 2026-10-07/09 | **décodeur** ; via PR #11321 |
| Armbian PR #11321 | série h616-vdec 7.3, AFBC/P010, 6K, VP9, VC-1, MPEG-4 | open 2026-11-10, head `pr2/feat/sunxi-h616-vdec-spec` | **adopter** pour la lane média |
| `x213212/rg40xxv-mainline` | port H700 DE33/RCQ two-phase/TCON/HDMI/scalers/IOMMU | working tree, pas upstream | **référence RCQ/TCON** ; cherry-pick display |
| LibreELEC `c38576a` | restore DRM AFBC | master | référence AFBC display |
| LibreELEC forum | H618 non supporté ; CPU 50-70 % | communauté | confirme l'avance capacité |

Vérifications locales : le noyau 7.3.6 du store n'a **ni `sun8i_rdma.c` ni
`sun50i_afbc.c`** dans `drivers/gpu/drm/sun4i` (grep `rdma|rcq` vide) ; notre
AFBC est un patch hors arbre. Le `nixbian-docs` `patches.drm` (sunxi-6.18)
contient 43 patches DE33 (planes, bindings, TCON, HDMI PHY) mais **pas**
d'AFBC/RCQ : c'est la série display upstream, pas la pile BSP 2026.

## 12. Planification de D — plus tard

**Décision** : D reste après F/fences et K/L ; il n'entre pas dans la boucle
capacité actuelle. Il est planifié comme chantier de fond, pas comme correctif.

| Élément | Décision |
|---|---|
| Déclencheur | F/fences ne corrigent pas les blocs 16x16 ; ou objectif upstream H616 ; ou besoin de writeback/TCON |
| Base | DE33 upstream v2/v8 + WIP `jernejsk/linux-1` + port H700 ; BSP 2026 = référence seulement |
| Décodeur | PR Armbian #11321, pas notre fork |
| Set minimal | `0218+0231` (1 cycle, GO), `0246` (1 cycle, GO conditionnel), RCQ 0223-0230 (4-8 cycles) |
| Découpage RCQ | branche dédiée, derrière Kconfig/param, tous les plans, matrice NV12 ; pas de merge avant gate |
| Coût | 4-8 cycles CI (4-13 h build) + jours de mise au point, un seul build noyau, banc `.28` |
| Gate | 4K NV12 identique, zéro timeout, 1080p/1440p inchangés ; si F/fences corrigent, D reste upstream-only |
| Interdits | `.27`, production, import BSP wholesale, deux agents sur le même worktree |

**Leçon (2026-12-09)** : le socle display aurait dû être la série DE33 upstream
et le port H700 dès le début, et le décodeur la PR Armbian #11321 ; nous avons
payé un fork local (AFBC/FBD/Kodi) qui reste utile pour la matrice de mesure et
la règle de format, mais qui ne doit pas devenir la base long terme.

**Prochaine action** : ne rien merger de D. La lane E (decoder sync) est
**lancée** : branche `feat/h616-vdec-pr11321`, worktree `h616-vdec`, base
`8d7cf90` ; adoption de la série `h616-vdec` de la PR #11321 (ou de la série
28 patches du main spike `b711482` pour l'AFBC H.265), sans build. Le pilote
buildera ensuite l'unique noyau E et testera le 4K50 Main10 AFBC 1:1.
La lane K2 (FFmpeg) est **lancée** en parallèle : branche
`feat/h618-afbc-import`, worktree `kodi-import` ; diagnostic de la sélection
0005, sans banc ni noyau.

## 13. Banc 2026-12-09 — le 4K10 HEVC reste P010

Le toplevel F (`rbmd0knl…`, noyau F + Kodi K `1fc1e7b`) est déployé sur `.28`.
Kodi 0013 publie bien `AFBC 1:1, coded size matches mode 3840x2160` et crée le
hwdevice avec `afbc_mode`, mais `CRendererDRMPRIME::Create` reste
`format=0x30313050` (P010), le plan vidéo n'a pas de fb, et le 4K50 Main10
part en GLES.

Le backlog #63 est plus précis : la série **Armbian 7.3** (743 patches)
contient `media-cedrus-Implement-AFBC-YUV420-formats-for-H265.patch` ; le noyau
F l'applique et **expose AS01** pour HEVC — `V4L2_REQUEST_AFBC=1` négocie
AS01, `sizeimage` 17,2 Mo contre 40,4 Mo P010, **62,2 img/s** en 4K50 Main10.
P010 est simplement placé avant les entrées AFBC HEVC dans `cedrus_formats[]`.
Le dossier local `patches/kernel/media-7.3` de la branche F n'a que l'AFBC
**VP9**, mais l'arbre final a bien le H.265 AFBC via la série Armbian. Le P010
du banc n'est donc pas un manque noyau : c'est la sélection utilisateur
(FFmpeg 0005 qui compare le coded paddé 3840x2176 au mode 3840x2160, ou le
`deviceOpts` de Kodi 0013). La lane K2 vérifie ; la lane E adopte la PR #11321
pour les correctifs reconstruct/offset/VP9/6K, pas pour ajouter un AFBC déjà
présent.

Le FFmpeg est le second suspect : la CLI patchée sur le banc avec
`V4L2_REQUEST_AFBC_MODE=3840x2160` rend P010 (40,4 Mo), alors que l'ancien
0001 avec `V4L2_REQUEST_AFBC=1` rendait AS01 (backlog #63). Le 0005, le
`v4l2_request_afbc_needed`, le call site de sélection et le dictionnaire
`deviceOpts` de Kodi 0013 sont à auditer. La lane K2 s'en charge.

Le test VP9 4K10 AFBC échoue aussi :
`v4l2_request_queue_decode: set controls failed … Invalid argument (22)`,
`CTL=00000000` ; le FBD n'est pas programmé.

Bilan : le Kodi 0013 (règle 1:1), le FFmpeg 0005 (mode par flux) et le FBD F
sont prêts ; le noyau F a l'AFBC H.265 via l'Armbian 743, mais la sélection
FFmpeg reste à corriger (coded paddé). Les deux lanes sont lancées ; le pilote
buildera le noyau E (1 cycle CI) et testera le 4K50 Main10 AFBC 1:1 puis le
FBD.

**Rapport E (2026-12-09)** : la branche `feat/h616-vdec-pr11321` (`36f45db`,
mergée ff dans `spike/h618-4k-all`) adopte les **58 patches** `h616-vdec` de
la PR #11321 (série 61 avec DI300) ; **61/61** en `git apply` sur la base
Armbian 7.3.6 + 743 patches, **59 propres + 2 fuzz** sur la base F. La série
Armbian 7.3 a déjà l'AFBC H.265 (`media-cedrus-Implement-AFBC-YUV420-formats-for-H265.patch`) ;
c'est notre série locale `media-7.3` qui ne l'avait pas. Le P010 du banc vient
donc probablement du FFmpeg 0005 : le coded HEVC 4K est paddé 3840x2176, le
mode 3840x2160, et le 0005 compare le coded au mode. K2 vérifie. E ajoute
E ajoute aussi reconstruct/offset `top=4`/VP9/6K. Build noyau CI **48319247654**
vert.

**Banc E (2026-12-09)** : toplevel `cypdj53513…` déployé sur `.28`. Le 4K50
Main10 reste P010 (`Create 0x30313050`, `AFBC 1:1` log, plan vidéo sans fb) ;
le noyau E expose AS01, donc le bloquant est bien la sélection FFmpeg 0005
(coded paddé 3840x2176 vs mode 3840x2160)/Kodi. Le VP9 4K10 échoue toujours
`set controls failed EINVAL` (`fb` RGB, `CTL=0`), malgré les correctifs VP9 de
la PR ; à traiter séparément (contrôles `V4L2_VP9` FFmpeg/noyau). K2 priorité
H.265.

**K2 (2026-12-09)** : `6474daf` corrige la comparaison coded → taille
affichée, vérifie le `S_FMT` et ne laisse le veto `V4L2_REQUEST_AFBC=0` que
pour le repli env ; CI `48324368001` verte. La CLI x86 en gdb donne bien
`needed=1` (HEVC 1080p/4K paddé). Le toplevel F `efaaae7` (`nkmpb0…`) est
déployé, mais Kodi 4K50 reste P010 : `AFBC 1:1, stream size matches mode`
puis `Create 0x30313050`. Le 0005 marche en CLI, pas dans le chemin Kodi
(`avctx->width/height` ou `hw_device_ctx`/`deviceOpts`) : **K2b/K3** à ouvrir.
VP9 EINVAL : racine dans `v4l2_request_vp9_init` (`fill_frame` avec `s->w/h=0`
→ `frame_width_minus_1=0xFFFFFFFF`) ; lane séparée.

**K2b / banc vert (2026-12-09)** : `2ba0e71` corrige la boucle d'énumération
AFBC : elle acceptait P010 (énuméré avant AS01 par le noyau E) tout en
loguant « AFBC requested ». Seules les entrées `.afbc` de la table sont
maintenant considérées. CI `48349544177` verte ; F `47857cd`, toplevel
`rvy8ij1…` déployé. Le 4K50 Main10 est enfin AFBC 1:1 : `Create
format=0x30315559 modifier=0x800000000000061 linear10=false`, `findPlane=true`,
`Map fourcc=0x30315559 3840x2160 planes=1 modifier=0x800000000000061`, plan
vidéo fb actif, aucun `commit_failed`/`ERANGE`/`WARN_ON`. Contrôle visuel à
faire : offset de 4 lignes (conformance window / Kodi 0007), propreté FBD et
fps. VP9 reste une lane séparée.

Documents détaillés associés : `docs/afbc/` (contrat Kodi↔FFmpeg, tests de
sélection, procédure de validation, investigation bruit/offset et intégration
CI/locks) ; état réel : bruit du rectangle gris signalé, non localisé.
