# Phase 1 du chantier 4K : ce qui est prouvé, et où s'arrête la preuve

> **État au 2026-12-02.** Cette page fige la première phase : elle décrit ce
> qui a été **mesuré sur la Zero 3 de banc**, ce qui reste expérimental, et ce
> que la phase 2 doit importer. Elle ne remplace pas le backlog (#70) pour
> l'historique des essais, elle le résume pour décider.

## 1. Ce qui marche, et comment le vérifier

### Le scaler DE33 scanne une image

C'était la question ouverte de tout le chantier : les plans VI du H616
exposent-ils réellement un chemin d'affichage YUV ? Réponse : oui, à condition
de déclarer scalables les canaux VI (`scaler_mask = 0x7`) et de poser le plan
**au-dessus** du plan primaire.

```
# Sur le banc, Kodi arrêté (il tient la maîtrise DRM)
drm-planes-test -f nv12 -s 3840x2160 -t 1920x1080 -d 20
```

Attendu : huit barres colorées nettes dans le quart haut-gauche de l'écran
(mode 4K), cadre blanc et croix au centre. Mesuré identique en `-f p010`
(10 bits) et en agrandissement `-s 1920x1080 -t 3840x2160`.

L'outil imprime aussi l'état réel du plan après `SetPlane` (`fb_id`,
`crtc_id`) : c'est la preuve écrite, l'écran n'étant que la confirmation.

### Trois pièges qui ont coûté la journée, et qu'il ne faut pas réapprendre

1. **`drmSetMaster()` est obligatoire** pour un outil hors session : sans lui
   le noyau répond `EACCES`, ce qui n'a rien à voir avec le format testé.
2. **`zpos`** : un plan overlay hérite d'un `zpos` inférieur à celui du plan
   primaire opaque de la console, donc l'image existe sans être visible. Kodi
   journalise exactement la même chose (`video plane zpos 0` contre
   `gui plane zpos 2`) — c'est l'explication de l'écran noir de G2.
3. **Les `commit wait timed out` ne viennent pas du plan VI** : ils
   apparaissent quand deux clients se disputent la maîtrise DRM. Avec un
   arrêt propre de Kodi, les commits du plan VI passent sans une erreur.

### Où en est le décodage

| contenu | décodage | affichage |
|---|---|---|
| 1080p H.264 | 142 img/s | GL, temps réel |
| 4K30 8 bits | 46,8 img/s | plan VI possible (NV12), non câblé dans Kodi |
| 4K50 Main10 P010 | 17,3 img/s | plan VI possible (P010), trop lent pour 50 i/s |
| 4K50 Main10 AFBC | 62 img/s | **non affichable** (voir §2) |

## 2. Ce qui reste expérimental

`packages.aarch64-linux.kernel-sunxi64-media-afbc` ajoute le décompresseur
AFBC des canaux VI (bloc FBD). Il **ne sort pas d'image** au 2026-12-02 :

- il s'applique proprement et les trois bugs connus du patch d'origine sont
  corrigés (base `+0x5000` et non `+0x4000`, `FMT_SEQ = 0x3210`,
  `afbc_mask = BIT(0)` pour le H616) ;
- les défauts IOMMU en rafale ont disparu, ce qui confirme ces corrections ;
- mais Kodi rejette le buffer à l'import EGL
  (`CEGLImage::SupportsFormatAndModifier`), et des `flip_done timed out`
  persistent sur le CRTC du GUI.

`kernel-sunxi64-media` (**sans** AFBC) reste donc l'état de référence, et le
banc tourne avec `nixelec.benchKodi.afbc = false`.

## 3. État des commits (fin de phase 1)

| Dépôt | Branche | Commit | Contenu |
|---|---|---|---|
| `nixelec-spike` | `spike/h618-7.3-4k` | `d6f2a0b` | AFBC sorti du profil par défaut, variante `kernel-sunxi64-media-afbc`, banc en `afbc = false` |
| `nixelec-spike` | idem | `249f0c1` | les trois corrections AFBC (base 0x5000, FMT_SEQ, afbc_mask) |
| `nixelec-spike` | idem | `3ef552a`, `dca0cd7` | `drm-planes-test` : mire, `zpos`, listing `IN_FORMATS` |
| `nixelec-docs` | `docs/h618-backlog` | `2f4f140` | cette page |

`nix flake check --system x86_64-linux --no-build` passe sur `d6f2a0b`.
Le noyau validé est `kernel-sunxi64-media` : 46 patches, le patch VI en
dernier, aucun patch AFBC.

## 4. Phase 2 : importer la pile DRM 2026

La référence est la série Allwinner de LibreELEC :
`projects/Allwinner/patches/linux/`, patches **0201 à 0259** pour ce qui nous
concerne. Elle porte le DE33 fait proprement, là où nous avons trois
retouches :

| LibreELEC | Ce que ça remplace chez nous |
|---|---|
| `0229-drm-sun4i-Add-hardware-RCQ-submission-for-DE33` | écriture MMIO directe : c'est la couche qui manque pour synchroniser les registres |
| `0231-drm-sun4i-Enable-DE33-plane-scalers` | notre `scaler_mask = 0x7` |
| `0246-drm-sun4i-Allocate-AFBC-framebuffer-metadata` … `0250-…-Enable-AFBC-on-H616` | notre portage AFBC |
| `0251-drm-sun4i-Handle-page-flips-without-TCON-vblank` | les `flip_done timed out` |
| `0241-drm-sun4i-Add-DE33-AYUV-plane-support` | les formats YUV des plans |

Ordre de travail : importer dans `nixbian` (couche de famille) plutôt que
dans le spike, une fois la série validée sur le banc — sinon on empile deux
implémentations concurrentes du même driver.

## 5. Pourquoi l'import de la série n'est pas le chemin court

Les 85 patches de LibreELEC qui touchent `drm-sun4i`, `drm-gem`,
`drm-bridge`, `iommu-sun50i` et `clk-sunxi-ng-de2` ont été appliqués dans
l'ordre sur une copie de notre arbre (7.3.6 + 743 patches Armbian) :
**54 passent, 31 échouent**, et ce ne sont pas des « déjà appliqués » mais
de vrais conflits de contexte (`Hunk FAILED`). Tout le cœur DE33 échoue
(0200-0259), parce que la série cible une base où le driver a été refondu —
alors que notre 7.3.6 descend d'une lignée plus récente, qui porte déjà le
driver de plans partagés (`sun50i_planes.c`, patch 0205 en amont).

Conséquence : importer, ce serait empiler deux implémentations concurrentes
du même driver. Les patches restent utiles comme **référence de valeurs**
(c'est ainsi qu'on a trouvé `0x5000`, `FMT_SEQ` et `afbc_mask`), pas comme
base de code.

## 6. Le blocage restant, tel qu'il est mesuré

Le décompresseur AFBC n'était pas seul en cause, et le driver non plus.
Deux verrous se sont succédé, tous deux **côté Kodi**, révélés par le relevé
de topologie de `drm-planes-test -T` :

```
CRTC 49 (mixer 0) : ACTIF 3840x2160
CRTC 66 (mixer 1) : inactif, aucun connecteur
HDMI-A 68 → encodeur 67 → crtc 49
plan 35 (AFBC) : possible_crtcs = mixer 0
plan 62 (GUI)  : possible_crtcs = mixer 1
```

L'HDMI est piloté par le mixer 0, et le seul canal doté d'un décompresseur
est le canal 0 : plan 35, même mixer. La cohérence voulue existe donc dans
le matériel.

**Verrou 1 — le mauvais CRTC.** `CDRMUtils::FindGuiPlane()` collecte tous
CRTC confondus le plan de plus haut identifiant qui ne supporte pas NV12,
puis adopte son CRTC. Sur un SoC où tous les CRTC alimentent une sortie
c'est un bon critère ; ici il désigne le plan 62 (mixer 1, sans sortie).
Symptômes mesurés : aucune image, et `vblank wait timed out` /
`flip_done timed out` faute de source de vblank sur ce CRTC.
Corrigé par `0008-gbm-gui-plane-active-crtc.patch` (nix-v4l2-request) : la
recherche est restreinte au CRTC de l'encodeur du connecteur.

Après ce correctif : `FindGuiPlane - using crtc: 49`, GUI sur le plan 45,
**zéro erreur noyau**. Le GUI est enfin sur le moteur qui alimente l'écran.

**Verrou 2 — le renderer.** Le plan vidéo 35 reste pourtant à `fb=0`, et la
lecture prend 18,5 s pour 8 s. Kodi enregistre deux renderers DRM PRIME :
`drm_prime_gles` (import EGL, composition GPU) et `drm_prime` (plan natif) ;
`CRenderManager` prend le premier dont la fabrique répond. Le réglage
`videoplayer.useprimerenderer` vaut **1 (GLES) par défaut** et la fabrique
native n'accepte que **0 (DIRECT)** : le plan natif n'est même pas candidat,
et l'import EGL est de toute façon enregistré en premier.

C'est ce chemin qui refuse l'AFBC : le message
`CEGLImage::SupportsFormatAndModifier - modifier ARM_BLOCK_SIZE=16x16` vient
de l'import EGL, jamais du noyau. Corrigé par
`0009-drmprime-preferer-plan-natif.patch` : défaut à DIRECT et plan natif
enregistré en premier, le renderer natif déclinant de lui-même ce que le
plan n'accepte pas.

## 7. État au 2026-12-03 : AFBC à l'affichage mesuré

Les deux correctifs Kodi (nix-v4l2-request, branche `feat/h618-afbc-kodi` :

| Patch | Rôle |
|---|---|
| `0008-gbm-gui-plane-active-crtc` | restreint `FindGuiPlane` au CRTC de l'encodeur du connecteur |
| `0009-drmprime-preferer-plan-natif` | défaut `useprimerenderer=DIRECT` et plan natif enregistré avant l'import EGL |

Sur le banc, noyau `kernel-sunxi64-media` (sans AFBC) :

- `FindGuiPlane - using crtc: 49`, GUI sur le plan 45, **zéro erreur noyau** ;
- `FindVideoPlane - using video plane 35`, et le plan **porte les images**
  (`fb=76/77/79` pendant la lecture, relevé par la sonde de plans) ;
- durée : **16,2 s pour 8 s** — le décodeur 10 bits reste le facteur limitant
  (~20 img/s sans AFBC).

Avec la variante `orangepizero3-media-afbc` (noyau avec décompresseur et
`V4L2_REQUEST_AFBC=1`) :

- `CDRMPlane::SupportsFormatAndModifier - found plane format (YU10) and
  modifier …` : Kodi accepte le buffer 10 bits **avec le modificateur AFBC**
  et le plan 35 le scanne ;
- durée : **9,26 s pour 8 s**, contre 18 s sans AFBC — l'AFBC décode et le
  résultat traverse l'affichage sans import EGL ;
- aucun `timed out`, aucun défaut de page, aucun défaut IOMMU.

Reste à confirmer **visuellement** que l'image est juste (l'AFBC peut
décoder sans erreur et produire des blocs mal disposés) et à mesurer la
stabilité sur une lecture longue. C'est le seul critère du backlog #70 qui
ne se lit pas dans un journal.

## 8. Ce que l'A/B du 2026-12-03 a établi

Trois lectures d'écran, même banc, même Kodi corrigé :

| Chemin | Résultat |
|---|---|
| Plan natif, **8 bits** (NV12, H.264 4K) | **correct** — mire nette, couleurs justes |
| Plan natif, **10 bits linéaire** (P010, HEVC Main10) | **bandes verticales vertes** |
| Plan natif, **10 bits AFBC** | **écran bleu uniforme** |

Deux conclusions, toutes deux mesurées hors de Kodi quand il le fallait :

1. **Le 10 bits linéaire est cassé au niveau driver, pas dans Kodi.** Une mire
   P010 4K→4K posée par `drm-planes-test`, Kodi arrêté, sort en bandes vertes.
   Les Kodi patches sont donc innocents, et le chemin NV12 qui fonctionne
   prouve que le plan natif est bien programmé par MMIO.
2. **L'AFBC n'est pas seulement mal configuré : il n'est pas piloté.** La
   référence 2026 programme le bloc FBD par `sun8i_rdma_write(layer->afbc_rdma,
   …)`, alors que le portage 7.3 écrit `regmap_write(layer->regs,
   SUN50I_FBD_CTL(base), …)`. Sur DE33 le décompresseur est derrière une
   **RDMA** : les écritures MMIO ne l'atteignent pas, d'où un écran bleu
   uniforme (constant) et non des blocs.

Précision observée à l'écran (2026-12-03) : la déformation du 10 bits linéaire
n'est pas figée — l'image reste parfois stable quelques secondes, puis part en
lignes horizontales chaotiques. Avec **zéro défaut IOMMU** pendant la lecture
(compté avant/après), ce n'est donc ni un débordement de tampon ni une page
non mappée : la lecture reste dans la mémoire valide et c'est l'**interprétation
du contenu** qui est fausse. Une mire statique donne des bandes vertes stables,
une vidéo réelle donne du chaos intermittent : la corruption suit les valeurs
de pixels, signature d'un désaccord de disposition binaire (profondeur/plan de
chroma), pas d'une adresse.

C'est le même écart d'architecture que celui identifié pour la soumission
(RCQ/RDMA) : `sun8i_rdma.c` n'existe pas en 7.3.6, et c'est lui qui manque.
Piste de reprise : porter le bloc RDMA et router le FBD à travers lui, en
suivant `0247`. Tant que ce n'est pas fait, le 10 bits correct reste le chemin
**GLES** (image juste, ~20 img/s), et `V4L2_REQUEST_AFBC=1` doit rester hors
du kiosque.

## 9. Preuve que le bloc FBD ignore l'MMIO

Tant que l'AFBC était écran bleu, l'hypothèse « il faut la RDMA » restait une
déduction de lecture de la série 2026. Elle est maintenant mesurée.

Le regmap des plans (`/sys/kernel/debug/regmap/1100000.planes-planes/registers`)
n'a pas de cache : sa lecture interroge le matériel. Le bloc FBD du canal 0 est
à `sun8i_channel_base(0x1000) + SUN50I_AFBC_DE33_OFFSET(0x5000) = 0x6000`.
Pendant une lecture AFBC réelle (`V4L2_REQUEST_AFBC=1`, deux acceptations
`found plane format (YU10)` dans le journal Kodi, donc le chemin de code a bien
tourné), les registres `0x6000` à `0x6014` lisent **tous zéro** — y compris
`FBD_FMT_SEQ`, que le driver écrit à `0x3210` en dur.

Autrement dit : `regmap_write(layer->regs, SUN50I_FBD_CTL(base), …)` n'atteint
pas le décompresseur. Ce n'est pas un réglage faux, c'est une écriture qui
n'arrive pas. Les couches VI, elles, latch par MMIO (la vidéo 8 bits s'affiche),
donc c'est bien le bloc FBD qui est dans un autre domaine de commit.

Côté série 2026, deux briques distinctes, à ne pas confondre :

- `0223` : `sun8i_rdma.c` est un **shadow logiciel** — une liste de régions
  réappliquées, pas un moteur ;
- `0229` : ajoute la **soumission RCQ matérielle** pour DE33, qui est le
  mécanisme par lequel le datapath prend réellement les valeurs.

Reprise : établir si le bloc FBD exige la RCQ ou si son horloge/domaine n'est
simplement pas ouvert en 7.3.6 (piste moins chère, à vérifier avant de porter
la RCQ). Sinon, porter `0229` et router le FBD à travers elle, en suivant
`0247`.

## 10. Le bloc FBD est piloté (2026-12-04)

La cause de l'écran bleu était une **erreur d'adresse dans notre portage**, pas
une architecture manquante : `sun8i_channel_base()` ajoute déjà `DE33_CH_BASE`
(0x1000), et le portage l'ajoutait une seconde fois. Le driver écrivait à
`0x1106000` au lieu de `0x1105000` — une page trop loin, dans un trou non
implémenté. La référence 2026 le dit sans ambiguïté :
`channel * DE33_CH_SIZE + 0x5000`, sans base de canal.

Corrigé (`ab71cb2`, noyau CI `47218461799` verte, variante AFBC incluse depuis
`298d41e`), les registres lisent enfin ce que le driver écrit, mesuré pendant
une lecture AFBC de bout en bout :

```
0x5000 = 0x00000011   FBD_EN | CLK_GATE
0x5004 = 0x00003210   FMT_SEQ canonique
0x5008 = 0x059f09ff   FBD_FMT
0x500c = 0x005a00a0   FBD_SIZE
```

et le plan vidéo 35 porte ses images (`fb=76/77/78/79`) pendant la lecture,
avec `FindVideoPlane - using video plane 35` sur un buffer
`YU10 + ARM_BLOCK_SIZE=16x16,MODE=SPLIT|SPARSE`. Aucune erreur noyau.

Débit en 2560x1440 Main10 : **5,2 s pour 5 s**, donc temps réel — le
décompresseur ne coûte plus rien au rendu.

Reste à valider : l'image **à l'écran** en 1440p, puis le 4K, qui exige de
lever le garde-fou Kodi (`0010` renvoie le 10 bits au-delà de 2560 au GLES et
masquerait donc l'AFBC 4K ; tester avec la révision `783c59a` de
`nix-v4l2-request`, antérieure au garde-fou).

## 11. 4K 10 bits temps réel validé (2026-12-04)

Après la correction d'adresse du bloc FBD, le 4K50 Main10 passe en AFBC sur le
plan natif et **l'image est juste**, confirmée à l'écran :

| Mesure (3840x2160, HEVC Main10, 400 images) | Valeur |
|---|---|
| Durée de lecture | 8,5 s pour 8 s (boucle) |
| CPU Kodi | 51 % d'un cœur |
| Température | 56 °C |
| Erreurs noyau | 0 |
| Format pris par le plan | `YU10` + `ARM_BLOCK_SIZE=16x16,MODE=SPLIT\|SPARSE` |

Chaîne complète, chaque maillon mesuré : décodeur V4L2 media-request en AFBC →
buffer `YU10` AFBC → `FindVideoPlane` choisit le plan 35 → décompresseur DE33
configuré (`FBD_EN`, `FMT_SEQ 0x3210`) → scanout temps réel.

À comparer aux états traversés dans la même journée : 18 s sans AFBC en GLES,
9 s avec AFBC mais écran bleu, puis temps réel avec image correcte.

### Ce qu'il reste avant de déployer

1. `0010` (garde-fou) doit viser uniquement le 10 bits **linéaire**
   (`modifier == DRM_FORMAT_MOD_LINEAR`) : en l'état il renvoie aussi l'AFBC au
   GLES, donc il masquerait le chemin qui vient d'être validé.
2. Le profil média doit passer `afbc = true` (noyau `kernel-sunxi64-media-afbc`)
   et le kiosque poser `V4L2_REQUEST_AFBC=1` — les deux ensemble, sinon le
   décodeur produit des tampons que rien ne scanne.
3. Valider sur du contenu réel et en lecture longue, pas seulement la mire de
   banc : le critère du backlog #70 qui interdit de conclure d'un build vert.
4. Repasser les sept critères du #70 avant tout déploiement de flotte.

## 12. Symptôme résiduel : blocs transitoires (2026-12-04)

Le 4K10 AFBC fonctionne, mais des blocs de 16x16 apparaissent **brièvement**,
aux mêmes endroits quand le contenu se répète.

Écarté par la mesure, dans cet ordre : programmation du bloc FBD (registres lus
et conformes à la référence champ par champ), mode alpha (corrigé, sans effet),
bande passante (1440p identique au 4K), format AFBC (**image figée en pause :
parfaitement propre**), absence de latch RCQ (des commits non bloquants rendent
les blocs bien plus fréquents, ce qui signe une course).

**Résolu le 2026-12-04 au soir**, par deux corrections appliquées ensemble :

- **cache de la configuration FBD** (`ce553c5`) : le bloc n'est plus réécrit à
  chaque image, seule l'adresse change. Douze écritures de registres par image
  tombaient au milieu d'un balayage ; c'était la cause du défaut continu ;
- **fence de flip** (`0011` de `nix-v4l2-request`) : le tampon n'est rendu au
  décodeur qu'une fois le flip pris effet.

Mesures après correction : 8,5 s pour 8 s (inchangé), CPU Kodi **38 %** au lieu
de 51 %, 53,5 °C, 0 erreur noyau, **1 h 29 de lecture continue**. Verdict
visuel : quelques blocs dans les **premières secondes**, puis image propre.

La rétention à trois images a été testée et **rejetée** : elle affame le tuyau
(l'écran ne montre plus que des lignes, Kodi à 348 % CPU). Le pool de tampons
FFmpeg est de 20 par défaut, donc ni l'affamement ni le recyclage n'étaient en
cause.

Détail complet des mesures et des deux directions ouvertes :
`nix-v4l2-request/docs/specs/drmprime-explicit-fencing.md` §14.

Piège de mesure : ne jamais juger l'image avec `debug.showloginfo` actif — la
fenêtre d'information de débogage de Kodi provoque un SIGSEGV dans
`CCPUInfoLinux::GetUsedPercentage` (coredump du 2026-12-04, 36 min de service).

## 12 bis. La fence de sortie : deux régressions et leur correction

La synchronisation d'affichage a coûté deux allers-retours, tous les deux
instructifs.

**Première faute — la fuite de descripteurs.** La fence de sortie était
demandée à *chaque* commit, mais seule la voie du plan vidéo la consomme. Les
commits de l'interface en créaient donc une par image que personne ne fermait :
mesure sur le banc, **981 `sync_file` ouverts pour une limite de 1024**, Kodi
en « Too many open files » après quelques minutes, plus aucun commit DRM
accepté, écran figé.

**Deuxième faute — le remède a cassé la synchronisation.** Pour colmater, la
fence précédente était fermée au début de chaque commit. Mais l'interface
commite en permanence : elle fermait donc la fence du plan vidéo **avant** que
le pont vidéo ne l'attende. La synchronisation ne protégeait plus rien, et
l'écran montrait un tampon balayé pendant que le décodeur l'écrivait — un grand
rectangle rouge sur les 80 à 95 % du bas, le haut déjà écrit restant correct.

**Correction retenue** : `OUT_FENCE_PTR` n'est demandé que pour le plan vidéo,
seul consommateur. Les commits de l'interface ne créent plus de fence (donc plus
de fuite), et celle du plan vidéo survit jusqu'à son attente. Un contrôle
`postPatch` vérifie que la demande reste bien à l'intérieur du bloc
`if (videoLayer)` — une régression de ce type fera échouer la build, pas
l'écran.

Mesures sur le système `hqpnzdq6…` (2026-12-05, 01:20) :

| Mesure | Résultat |
|---|---|
| Débit du VPU | 45,7 images/s sur une fenêtre de 10 s (500 attendues), écart dû à la mesure SSH |
| Descripteurs | 60 → 60 pendant la lecture |
| Erreurs noyau | 0 |
| Fences non signalées | 0 |
| Délais d'attente de tampon | 0 |

## 12 ter. Le plafond de l'écran : 4K30, pas 4K50

L'EDID du téléviseur de banc (Samsung, 95x54 cm) déclare les VIC 93, 94, 95 et
98-100 — soit 4K24, 4K25, 4K30 — mais **pas les VIC 96 et 97**, c'est-à-dire ni
4K50 ni 4K60. L'entrée est en HDMI 1.4 : le mode actif est
`3840x2160 @ 30 Hz`, horloge pixel 297 MHz.

Conséquence : un contenu à 50 images/s ne peut pas être affiché à 50 Hz sur cet
écran, quel que soit le travail côté décodeur. Pour de vrais films (23,976), le
mode 4K24 est déclaré et l'écran est dans son mode idéal. La mire à 50 fps est
un signal de contrainte, pas un cas d'usage.

## 12 quater. Correction importante : la mire de validation ne validait pas l'AFBC

La mire de 8 secondes qui a servi à valider le 4K10 fait **138 Ko**. C'est une
image quasi statique : en AFBC, tous ses superblocs se codent en « couleur
constante », donc les **corps de blocs sont vides**. Le décompresseur n'a
quasiment rien à lire.

Autrement dit, la validation du 2026-12-04 prouvait que l'en-tête AFBC, la
géométrie et le latchement du FBD sont corrects — pas que la décompression
d'un flux réel fonctionne. Dès qu'on met du contenu en mouvement, le défaut
apparaît.

### Symptôme avec du contenu réel

Un grand bloc prend les couleurs de l'image elle-même (rouge le plus souvent,
parfois jaune ou vert, comme les barres de la mire), sur 80 à 95 % de la
hauteur, le haut restant correct. Il scintille.

### Ce qui a été mesuré et écarté

| Hypothèse | Test | Résultat |
|---|---|---|
| Course décodeur/affichage | fence de sortie + attente du flip | réduit les blocs, **pas** le rouge |
| Images B | clip `bframes=0` | rouge aussi |
| Profondeur 10 bits | clip 8 bits 4K50 | rouge aussi |
| Bande passante | 4K24 à 42 Mbit/s | **beaucoup mieux**, un peu de rouge |
| Résolution | 1080p upscalé | **pire** |
| Horloge du DE | 600 MHz | déjà au maximum |
| Taille du tampon | formule cedrus | conforme (17 234 976 o attendus) |
| Chemin GPU (sans AFBC) | plan XR24 | image correcte, **81 % CPU**, trop saccadé |

Le débit ne corrèle pas : 14 Mbit/s donne du rouge, 42 Mbit/s en donne
beaucoup moins. La cadence ne corrèle pas non plus (24 mieux que 30 et 50).

### Conclusion honnête

Le bloc FBD/ABFD du DE33 n'est **pas documenté** dans l'arbre amont, et ses
registres ont été retrouvés par rétro-ingénierie. Tant qu'on n'a pas la
référence constructeur (manuel H616 section DE, ou pilote BSP `disp_al_afbd`),
corriger à l'aveugle revient à jouer aux devinettes sur des adresses.

État : **le 4K10 AFBC n'est pas validé sur contenu réel.** Le repli GPU est
correct mais coûte 81 % d'un cœur, ce qui ne tient pas. Prochaine étape :
obtenir la référence FBD, comparer champ par champ, puis décider.

## 13. Promotion vers le kiosque (hors périmètre de cette branche)

Le banc valide la chaîne, mais rien n'est encore dans le profil : tout passe par
`--override-input` et par le module `bench-kodi`. Quatre étapes, dans cet ordre,
et les deux dernières se font hors de `nixelec-sunxi64`.

1. **Noyau** : `kernel-sunxi64-media-afbc` existe (`parts/modules.nix`) mais la
   cible de banc `orangepizero3-media-afbc` reste la seule à l'utiliser. Le
   profil média de flotte devra passer `afbc = true` — décision à prendre après
   les critères du backlog #70, pas avant.
2. **Kodi** : les patches `0008` (CRTC de l'encodeur), `0009` (plan natif),
   `0010` (garde-fou linéaire) et `0011` (fence de flip) vivent sur
   `feat/drmprime-fence` de `nix-v4l2-request`. Il faut un rev de référence et
   un `nix flake update v4l2request` **délibéré** dans HavenOS — pas un update
   en passant, la parité de cache en dépend.
3. **Kiosque** : `V4L2_REQUEST_AFBC=1` doit être posé par le module de kiosque,
   pas par le banc. Les deux ensemble (noyau + variable), sinon le décodeur
   produit des tampons AFBC que rien ne scanne.
4. **Ordre de mise en service** : d'abord un host de banc, puis comparaison
   A/B sur contenu réel, puis la flotte.

Piège : `V4L2_REQUEST_AFBC=0` avec un noyau AFBC n'est pas neutre — le
décodeur produit du linéaire, et le 4K10 linéaire repasse par le scaler, donc
par le garde-fou `0010` et le GLES (correct mais lent). Les deux réglages vont
ensemble.

## 14. Ce qu'il ne faut pas faire

- **Ne pas activer `V4L2_REQUEST_AFBC=1` sur le kiosque** : le noyau de
  flotte (7.0.14) n'a ni plans VI YUV ni AFBC à l'affichage. Le décodeur
  produirait des tampons que rien ne peut scanner, et Kodi retomberait sur GL.
- **Ne pas déployer** avant que les sept critères du backlog #70 soient tous
  satisfaits, dont celui qui a piégé tout le monde : l'image **visible et
  juste**, pas seulement le plan programmé.
- **Ne pas conclure d'un build vert** : le portage AFBC compilait, annonçait
  ses modificateurs dans `IN_FORMATS`, et ne sortait aucune image.
