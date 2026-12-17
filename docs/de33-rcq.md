# RCQ matérielle pour le DE33 (H616/H618)

Branche : `feat/de33-rcq`, ouverte depuis `spike/h618-7.3-4k` (`60d7d50`).
Statut : **exploration**. Aucun build, aucun merge avant validation du mode
alpha AFBC (voir « ordre des travaux »).

## Le problème visé

Le 4K 10 bits en AFBC affiche des blocs de 16x16 qui vont et viennent, à des
places qui reviennent quand le contenu se répète — mesuré le 2026-12-04 sur le
banc Zero 3, aussi bien en 1440p qu'en 4K, donc sans lien avec la bande
passante.

**Prémisse testée et écartée le 2026-12-04.** L'absence de latch atomique avait
été avancée comme cause possible. Deux mesures la contredisent :

1. le mode alpha corrigé (`60d7d50`, `CTL` lu à `0xff000015`, donc `LAYER` bien
   appliqué) ne supprime pas les blocs ;
2. rendre les commits non bloquants (`KODI_GBM_DISABLE_ASYNC_FENCE=1`) rend les
   blocs **beaucoup plus fréquents**. Un défaut d'atomicité des registres ne
   dépend pas de la cadence des commits ; une course décodeur/affichage, si.

La cause est donc une **synchronisation décodeur/affichage**, pas la
programmation du bloc FBD. Ce chantier reste une amélioration d'architecture
(le DE33 n'a aucun latch, ce qui est un fait), mais il n'est **pas** la
réponse à ce symptôme. Ne pas le merger en croyant corriger les blocs.

## Ce que fait réellement notre arbre

Vérifié dans `sun8i_mixer.c` et `sun55i_de.c` (7.3.6 + patches) :

- `uses_rcq` n'est vrai que pour **une** configuration, le sun55i (v35x) ;
- le DE33 a des chemins explicites `de_type == SUN8I_MIXER_DE33 &&
  !mixer->cfg->uses_rcq`, donc **tout passe en MMIO direct**, plans compris ;
- `sun55i_de.c` (1215 lignes) implémente une file, mais pour la carte de
  registres du v35x (`0x100000 + chn * 0x20000`, OVL à `+0x1000`, VSU à
  `+0x4000`, TFBD à `+0x5400`) — **ne pas la confondre** avec le DE33 ;
- `sun8i_rdma.c` est **absent** de notre arbre.

Conséquence : l'AFBC n'est pas « la seule partie non latchée ». Sur DE33, rien
n'est latché. Si l'absence de latch cassait quelque chose, le 4K NV12 en MMIO
direct serait cassé aussi — et il est correct. C'est pourquoi ce chantier est
une amélioration d'architecture, pas un correctif du symptôme.

## Ce que fait la pile de référence

Série LibreELEC 2026 (`projects/Allwinner/patches/linux`), par J. Skrabec :

| Patch | Rôle |
|---|---|
| 0223 | helper de shadow (regions + `dirty`) |
| 0224 | plans VI sur shadows |
| 0225 | plans UI sur shadows |
| 0226 | blocs de traitement VI |
| 0227 | scalers UI |
| 0228 | suppression du plumbing regmap des plans |
| 0229 | **soumission RCQ matérielle pour DE33** : head list, blocs de 32 octets alignés en mémoire cohérente, armement à la validation atomique, attente que le fetch précédent soit consommé, repli CPU si le matériel n'a pas consommé |
| 0230 | suppression des regmaps du mixer |

## Applicabilité mesurée sur 7.3.6

Test réel, `patch --dry-run` puis application en séquence sur une copie vierge
de l'arbre (`scratch/rcq-check`) :

```
0223  ECHEC  7 hunks      (modifie sun8i_rdma.c, absent chez nous)
0224  ECHEC  8 hunks
0225  OK
0226  ECHEC 10 hunks
0227  ECHEC  4 hunks
0228  ECHEC  2 hunks
0229  ECHEC 16 hunks
0230  ECHEC  2 hunks
```

**Import direct non viable**, même conclusion que pour la série AFBC : notre
7.3.6 descend d'une lignée où le moteur RDMA/shadow n'existe pas encore.

## Plan de portage proposé

1. Importer `sun8i_rdma.c/.h` **version 2026** (celle d'après 0229, avec head
   list et armement) — la version extraite du 0223 (101 lignes) est l'ancienne,
   simple copie MMIO, insuffisante.
2. Brancher l'allocation des shadows et l'armement dans `sun8i_mixer.c` pour
   `SUN8I_MIXER_DE33`, sans toucher au chemin v35x.
3. Convertir les plans VI/UI à l'interface shadow.
4. Router les écritures du bloc FBD (`sun50i_afbc.c`) par cette interface.
5. Mesurer.

## Critères de succès (à ne pas négocier)

- 4K NV12 : image identique à aujourd'hui, aucun changement mesurable ;
- 4K10 AFBC : plus aucun bloc transitoire ;
- aucun `RCQ` en timeout ni `page fault` dans `dmesg` sur 30 min de lecture ;
- 1080p/1440p inchangés ;
- aucun chemin v35x modifié.

## Ordre des travaux

Le mode alpha (correctif `60d7d50`, noyau CI `47271426834`) est testé **avant**
toute écriture de code ici. S'il supprime les blocs, ce chantier reste une
amélioration d'architecture et n'est pas mergé dans la foulée. S'il ne les
supprime pas, ce chantier devient le candidat principal et le point 4
(router le FBD) est le premier à mesurer.

## Risques

- Touche **tous** les plans : une régression NV12 casserait le kiosque actuel.
- Deux implémentations de file coexistent dans l'arbre (v35x et DE33) : toute
  confusion entre les deux cartes de registres produirait des écritures dans
  le vide, comme le décalage d'une page du bloc FBD l'a déjà montré.
- Coût : chaque itération est un build noyau CI (~50 min) plus un cycle
  d'installation sur le banc.

## Page faults DE33 à l'arrêt de Kodi (mesuré 2026-12-17)

Constat distinct du chantier RCQ, et **antérieur** à lui : sur les deux bancs
H618 en 7.3.6, arrêter `kodi-gbm` alors que le CRTC est déjà inactif (Kodi a
éteint l'écran par `powermanagement.displaysoff`) produit une rafale de page
faults `sun50i-iommu` (`master 0`, `dir rd`) à ~60 Hz, une par trame
(`0xfc000000` sur Orange Pi Zero 3, `0xfe000000` sur H96 Max H618).

Cause mesurée : `sun4i_framebuffer.c` utilise
`drm_atomic_helper_commit_tail_rpm()`, donc `drm_atomic_helper_commit_planes()`
avec `DRM_PLANE_COMMIT_ACTIVE_ONLY`. Quand le CRTC est inactif, le helper saute
la désactivation du plan GUI (plan 45) provoquée par le retrait du framebuffer
à la fermeture du fd DRM ; la couche UI reste programmée dans le DE33 avec
l'ancienne IOVA (démappée), puis la restauration fbdev réactive le CRTC et ne
reprogramme que le plan 41. Le moteur relit l'adresse morte à chaque trame.

Le correctif est sur `dev-h618-4k` (pas sur cette branche) :
`0004-drm-sun4i-stop-mixer-layers-on-crtc-disable.patch` (commit `7b3ccd8`,
backlog `147b81e`) ajoute un hook `disable()` aux ops du moteur, appelé depuis
`sun4i_crtc_atomic_disable()`, qui écrit `ATTR=0` sur toutes les couches du
CRTC. Il est **sauté quand `uses_rcq` est vrai** : ce chantier RDMA/RCQ n'est
donc ni modifié ni prérequis. Le noyau `media-afbc` correspondant est construit
par la CI ARM native (`49942480283`, drv `fiwlb8…`, sorties poussées au cache
`nixelec`) et installé en génération de boot sur les deux bancs (HavenOS
`f97f993`, toplevels `lffy2ll…` / `g34slnz…`) : `extlinux` pointe le noyau
patché, mais **`uname -r` et `/run/current-system` restent ceux de l'ancienne
génération** tant qu'il n'y a pas eu de reboot. Après accord, la Zero 3 a
rebouté dans `lffy2ll…` (`cmdline` et fermeture vérifiés) et **3 rejouages
consécutifs ont donné 0 faute** (`/tmp/fault-fixed-{1,2,3}.log`, compteur
`dmesg` à 0). La H96 #2 a ensuite été atteinte par câble RJ45 direct en IPv6 lien-local
(`fe80::9e:c3ff:fe55:11de%enp196s0f3u1u4`), génération `g34slnz…` et noyau
patché vérifiés : **3 rejouages consécutifs à 0 faute**
(`/tmp/fault-fixed-23-{1,2,3}.log`). Le « Busy » vu dans Kodi sur cette carte
vient de `CSysInfoJob::IsInternet()` sans réseau : `wlan0` n'existe pas, car
`aic8800_bsp`/`aic8800_fdrv` sont absents des fermetures noyau ancienne et
nouvelle (lacune préexistante, sans rapport avec le patch DE33).
