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

- Une PNG extraite de `4k50-main10-120s.mp4` par **décodage logiciel** a été
  créée sur le banc puis copiée localement (scratch de session :
  `frame-source.png`, `frame-source-small.png`, `frame-grey-crop.png`).
- L'analyse visuelle de la version réduite décrit une mire à bandes colorées,
  avec un rectangle semi-transparent « gris » en bas à droite, et un **bruit
  de tramage/damier structuré dans la moitié supérieure** des bandes ; la
  moitié inférieure est lisse. Le crop 340×180 a donné
  `YAVG=33742.3`, `YMIN=9844`, `YMAX=53915` sur l'échelle 16 bits, mais il
  inclut des bandes colorées et une ligne diagonale : ce n'est **pas** une
  mesure de la zone grise seule.
- Conclusion intermédiaire : le motif granuleux est **déjà présent dans la
  frame décodée en logiciel**. Cela renforce H1 (contenu source / tramage
  volontaire) et rend moins probable une création de bruit par AFBC. Ce n'est
  pas une preuve : il reste à vérifier que AFBC n'ajoute pas un delta par
  rapport à P010 sur la même frame.
- Comparaison exécutée au retour du banc (2026-12-09, `.28` toplevel
  `rvy8ij1…`) avec le binaire K2b
  `/nix/store/8034dwn7da2kfi9h2vrx14m1qmwp9b4f-ffmpeg-6.1.6-bin/bin/ffmpeg` :
  - S (logiciel) et P (P010 matériel, log `AFBC off`) sont **byte-identiques**
    sur la première frame : `sha256=8d572b36…`, 24 883 200 octets chacun ;
  - A (log `selecting AFBC capture format AS01`, `pixelformat=AS01`,
    `sizeimage=17234976`) ne peut pas être exporté en P010 logiciel :
    `Failed to transfer data to output frame: -22` (`sw_format = NONE` pour
    AS01). Le fichier raw AFBC reste vide ; la comparaison pixels A/P n'est
    donc **pas réalisable** par cette voie.
- Verdict P1 : H1 est favori (mire avec tramage/damier déjà dans le fichier),
  H2/H3/H4 restent non prouvés faute de chemin de lecture des pixels AFBC.
  Ne pas en déduire un défaut noyau : aucun correctif FBD/VSU/reconstruction
  n'est justifié par ces mesures.
- Le banc `.28` a d'abord été éteint à la demande de l'utilisateur (`No route
  to host`), puis rallumé ; la comparaison a alors été exécutée (voir ci-dessus).
- Aucune mesure de l'offset de 4 lignes n'a été faite. Le verdict utilisateur
  « presque parfait, encore un peu de bruit » reste la description visuelle
  de référence.

## 6. Suite

1. Exécuter la comparaison A/P/S et classer H1/H2/H3/H4.
2. Vérifier séparément le compose/crop de 4 lignes.
3. Seulement ensuite décider : correctif FFmpeg/Kodi côté recadrage, correctif
   noyau E de reconstruction, ou réglage d'affichage mesuré.

## 7. Commandes utilisées au retour du banc

Binaire K2b copié sur `.28` :
`/nix/store/8034dwn7da2kfi9h2vrx14m1qmwp9b4f-ffmpeg-6.1.6-bin/bin/ffmpeg`.
Décodage de **la même première frame** (pas de `-ss`, pas de seek) dans les
trois chemins, puis comparaison des fichiers raw P010 :

```sh
FF=/nix/store/8034dwn7da2kfi9h2vrx14m1qmwp9b4f-ffmpeg-6.1.6-bin/bin/ffmpeg
C=/var/lib/kodi/4k50-main10-120s.mp4
$FF -loglevel error -i "$C" -frames:v 1 -pix_fmt p010le -f rawvideo -y /tmp/frame-sw.raw
env -u V4L2_REQUEST_AFBC -u V4L2_REQUEST_AFBC_MODE $FF -loglevel info \
  -hwaccel drm -hwaccel_output_format p010le -i "$C" -frames:v 1 \
  -pix_fmt p010le -f rawvideo -y /tmp/frame-p010.raw
env -u V4L2_REQUEST_AFBC V4L2_REQUEST_AFBC_MODE=3840x2160 $FF -loglevel info \
  -hwaccel drm -hwaccel_output_format p010le -i "$C" -frames:v 1 \
  -pix_fmt p010le -f rawvideo -y /tmp/frame-afbc.raw
sha256sum /tmp/frame-{sw,p010,afbc}.raw
```

Vérifier dans les logs que P logue bien P010 (`selecting capture format P010`)
et A logue bien AS01 (`selecting AFBC capture format AS01`, `pixelformat=AS01`).
Si `-hwaccel_output_format p010le` n'est pas accepté par ce build, utiliser
`drm_prime` puis `-pix_fmt p010le` en sortie et vérifier le fourcc rendu.

## 8. P1b — comparaison 8 bits / 10 bits (2026-12-13)

Première frame extraite en décodage logiciel de `4k50-8bit.mp4` (NV12) et de
`4k50-main10-120s.mp4` (AFBC), réduite à 960×540 et analysée visuellement :
les deux mires contiennent le même rectangle gris semi-transparent en bas à
droite, avec un **tramage/damier régulier dans sa moitié supérieure** et une
moitié inférieure lisse. Ce motif est donc **volontaire dans la source** pour
comparer transparence tramée (8 bits) et lisse (10 bits).

Verdict P1 : le « bruit dans le rectangle gris » signalé par l'utilisateur est
le motif de la mire, pas un artefact AFBC. H1 est confirmé ; aucun correctif
FBD/VSU ni changement de reconstruction n'est justifié.

Offset de 4 lignes : les `Map` successifs loguent `crop=0+0` et aucun décalage
n'a pu être mesuré avec un repère horizontal dédié. Ce point reste non mesuré,
pas un défaut constaté.
