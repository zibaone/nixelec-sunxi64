# Bruit dans le rectangle gris et offset de 4 lignes

État : **non résolu**. Le 2026-12-09, le 4K50 Main10 est bien AFBC 1:1
(`YU10`, modifier AFBC, `CTL=ff000015`), mais l'utilisateur voit encore « un
peu de bruit dans le rectangle gris » sur `4k50-main10-120s.mp4`.

Aucun réglage FBD/VSU ne doit être modifié avant que le bruit soit localisé :
`CTL=ff000015` prouve la programmation FBD 1:1, pas la propreté du contenu.

## 1. Hypothèses à distinguer

- **H1 — source/encodage** : le clip contient déjà le grain dans la zone grise.
- **H2 — décodage cedrus HW** : P010 et AFBC diffèrent du décodage logiciel de
  la même façon ; le défaut ne vient pas de la compression AFBC.
- **H3 — AFBC/reconstruction** : AFBC diffère de P010, par exemple reconstruction
  10 bits AFBC de la série E ou offset de compose mal recadré.
- **H4 — affichage/scaler** : P010 et AFBC décodés à l'identique, mais plan
  DRM/FBD/VSU dégrade l'image. Le bruit observé « en 1:1 » est moins cohérent
  avec un scaler, sans l'exclure.
- **H5 — offset de 4 lignes** : défaut géométrique, distinct du bruit, lié à
  `V4L2_SEL_TGT_COMPOSE` et au recadrage Kodi 0007.

## 2. Comparaison à trois sorties

Sur **la même frame** (même timestamp, même index) du même clip :

1. **S** — décodage logiciel, référence ;
2. **P** — décodage HW cedrus, capture P010 linéaire ;
3. **A** — décodage HW cedrus, capture AS01 AFBC, reconverti en P010 après
   décompression pour comparaison (ne jamais compter les octets AFBC avec une
   image P010).

Comparer par crop de la zone grise et par frame complète : hash `framemd5`,
PSNR, ou diff visuelle sauvegardée. Noter le timestamp et la commande de chaque
sortie pour empêcher toute comparaison de frames voisines dans ce clip animé.

Commandes préparées (non encore exécutées) :

```sh
# S — référence logicielle
<ffmpeg> -ss <t> -i <clip> -frames:v 1 -pix_fmt p010le -f rawvideo software.raw

# P — HW sans mode env : P010 forcé, aucune demande AFBC
env -u V4L2_REQUEST_AFBC -u V4L2_REQUEST_AFBC_MODE \
  <ffmpeg> -hwaccel drm -hwaccel_output_format p010le \
  -ss <t> -i <clip> -frames:v 1 -pix_fmt p010le -f rawvideo hw-p010.raw

# A — HW avec mode env : AS01 puis export P010 pour comparaison
env -u V4L2_REQUEST_AFBC V4L2_REQUEST_AFBC_MODE=3840x2160 \
  <ffmpeg> -hwaccel drm -hwaccel_output_format p010le \
  -ss <t> -i <clip> -frames:v 1 -pix_fmt p010le -f rawvideo hw-afbc.raw
```

Vérifier d'abord que P logue bien P010 et A logue bien AS01 + `pixelformat=AS01`.
Si `-ss`/seek ne garantit pas la même frame, préférer `-frames:v N` en lecture
séquentielle depuis le début et compter l'index. Enregistrer aussi les crops
PNG de la zone grise (mêmes coordonnées).

## 3. Arbre de décision

- **A ≈ P ≈ S** : H1/H4 ; le bruit n'est pas introduit par AFBC. Comparer avec
  une lecture 8 bits NV12 et vérifier la source.
- **A ≈ P ≠ S** : H2 ; chercher dans le décodeur cedrus, pas dans AFBC.
- **A ≠ P** : H3 ; isoler `reconstruct-10-bit...` et le compose `top=4`.
- **A = P = S au pixel près mais bruit visible** : H1 ou H4 ; ne pas modifier
  les chemins de reconstruction.

`≈` doit être défini : hash identique pour l'absence de différence, PSNR + crop
sinon. Ne pas déclarer une cause sur un simple regard d'écran.

## 4. Offset de 4 lignes, à vérifier séparément

La série E ajoute `report-the-H-265-AFBC-picture-offset…` : le pilote publie
`top = 4` dans `V4L2_SEL_TGT_COMPOSE`/`COMPOSE_BOUNDS` pour AFBC H.265. La PR
E indique que Kodi doit exploiter ce rectangle compose.

Risque noté par K2 : si la conformance window a `top>0`, FFmpeg ne réduit que
`crop_bottom` et Kodi 0007 scannerait `crop_top` lignes de trop. Une image
décalée de 4 lignes serait donc un problème 0007, pas 0005.

À relever ensemble : coded/display size, crop_top/crop_bottom de Kodi, rectangle
compose V4L2, et test pattern avec repères horizontaux. Ne pas confondre cette
vérification géométrique avec la comparaison de bruit.

## 5. État des preuves déjà acquises

- Une PNG extraite de `4k50-main10-120s.mp4` par décodage logiciel a été créée
  sur le banc puis copiée localement (`frame-source.png`, scratch de session).
  L'analyse visuelle de cette image a expiré : **aucune conclusion H1** ne doit
  en être tirée.
- Aucune comparaison A/P/S, aucun PSNR et aucune mesure de l'offset de 4 lignes
  n'ont encore été exécutés.
- Le verdict utilisateur « presque parfait, encore un peu de bruit » reste la
  seule description disponible du défaut.

## 6. Suite

1. Exécuter la comparaison A/P/S et classer H1/H2/H3/H4.
2. Vérifier séparément le compose/crop de 4 lignes.
3. Seulement ensuite décider : correctif FFmpeg/Kodi côté recadrage, correctif
   noyau E de reconstruction, ou réglage d'affichage mesuré.
