# Tests de la sélection AFBC sans matériel

État : **implémenté le 2026-12-09** (commit userspace `4c41c97`) et validé en
local sur x86_64. CI aarch64 `49158658693` : **verte** (`gate-x86_64` et
`build-aarch64`).

## 1. Objectif de couverture

Empêcher trois classes de régression :

1. choisir P010/NV12 dans la boucle AFBC alors qu'un format AFBC est disponible ;
2. choisir AFBC pour un flux non affiché 1:1 ;
3. accepter une profondeur AFBC incompatible (AS12 sur un flux 10 bits).

Le test ne doit pas dépendre de `/dev/video0`, de `/dev/dri/card0` ni d'un banc.
Il doit s'exécuter sur x86_64 comme sur aarch64 dans `nix flake check`.

## 2. Refactor minimal proposé

Extraire la décision de choix dans une fonction indépendante des ioctls, par
exemple :

```c
struct afbc_candidate {
    uint32_t pixelformat;   /* fourcc fourni par ENUM_FMT */
    int afbc;               /* champ .afbc de la table */
    uint32_t drm_format;    /* DRM_FORMAT_YUV420_10BIT pour AS01 */
};

/* Retourne 1 et *selected si un format AFBC est retenu, sinon 0. */
int select_afbc_capture_format(const struct afbc_candidate *formats, size_t n,
                               int bit_depth,
                               unsigned mode_w, unsigned mode_h,
                               unsigned display_w, unsigned display_h,
                               uint32_t *selected);
```

Règles :

1. `display_w/h` doit être strictement égal à `mode_w/h` ;
2. seuls les candidats `afbc != 0` sont autorisés ;
3. pour `bit_depth == 10`, seul `DRM_FORMAT_YUV420_10BIT` est retenu ;
4. l'ordre d'énumération est conservé : si plusieurs AFBC valides existent, le
   premier gagne ;
5. absence de candidat valide → 0, chemin linéaire et warning côté appelant.

Le `S_FMT`, les logs et la relecture du format négocié restent dans
`v4l2_request_select_capture_format()` : le test ne simule pas le matériel, il
teste la règle réelle utilisée par le driver userspace.

## 3. Matrice de tests

| Cas | Entrée | Attendu |
|---|---|---|
| P010 énuméré avant AS01 | `[P010(afbc=0), AS01(afbc=1)]`, 10 bits, mode=display 3840×2160 | `AS01` |
| AS01 avant P010 | `[AS01(afbc=1), P010(afbc=0)]`, mêmes tailles | `AS01` |
| P010 seul | `[P010(afbc=0)]` | linéaire, 0 |
| AS12 seul sur 10 bits | `[AS12(afbc=1), P010(afbc=0)]` | linéaire, pas AS12 |
| NV12 seul | `[NV12(afbc=0)]` | linéaire, 0 |
| Mode différent | AS01 présent, mode 1280×720, display 3840×2160 | linéaire |
| Coded paddé | coded 3840×2176, display/mode 3840×2160 | AS01 (coded hors décision) |
| Veto env | per-stream=0, veto=1 | linéaire |
| Per-stream autoritaire | per-stream=1, veto=1 | AS01 |
| Profondeur 8 bits | AS12 puis AS01, 8 bits | AS12 si règle 8 bits ajoutée, sinon linéaire |
| Ordre stable | deux AFBC valides | premier énuméré retenu |

Attention au cas 8 bits : la règle actuelle est 10 bits seulement ; ne pas
écrire un test qui inventerait un choix AFBC 8 bits déjà validé sur H618.

## 4. Implémentation du check Nix

Nouveau `checks.<system>.afbc-selection`, à côté de `afbc-hwdevice-opt` :

- compiler un petit programme C qui inclut la fonction extraite et exécute la
  matrice ci-dessus ;
- échec dès qu'un choix diffère, avec le cas dans le message ;
- `device=NULL` n'est pas requis ici : aucun appel V4L2/DRM n'est nécessaire ;
- lancer ce check dans le job `build-aarch64` (check du flake) et dans le job
  x86_64 pour éviter les divergences d'architecture.

Le check doit être lié au code réellement construit par
`ffmpeg-v4l2request`, pas à une copie de la table dans un fichier de test. Une
inclusion directe du module refactoré, ou une petite bibliothèque partagée,
est préférable à un `-D...` qui dupliquerait la règle.

## 5. Tests d'intégration sur le format négocié

Le choix pur ne couvre pas un pilote qui répond P010 à un `S_FMT AS01`. Ajouter
un second test, avec un faux backend `ioctl` ou un module d'injection :

- demande AS01 → backend renvoie AS01 : descriptor AFBC autorisé ;
- demande AS01 → backend renvoie P010 : warning, chemin linéaire ;
- échec de `S_FMT` : `afbc_refused`, chemin linéaire.

Ce test doit vérifier la sortie de `v4l2_request_get_capture_format()` et
l'absence de descriptor AFBC construit sur un tampon linéaire. Si un faux
`ioctl` est trop coûteux, le garder en seconde étape ; ne pas le remplacer par
un simple grep du log, qui ne prouverait pas le comportement.

## 6. Ce qui reste hors CI

- le `Create`/`Map` Kodi, le framebuffer réel et le `CTL` FBD ;
- le bruit visuel, l'offset de 4 lignes et les fps ;
- le VP9 EINVAL (`v4l2_request_vp9_init`).

Ces validations restent sur le banc `.28`, selon [validation-banc.md](validation-banc.md).
Ne pas annoncer « AFBC validé » sur la seule base des checks x86/aarch64.

## 7. Implémentation livrée

- `pkgs/ffmpeg-v4l2request/patches/0006-v4l2-request-afbc-select-helper.patch`
  ajoute `libavcodec/v4l2_request_afbc.h` (déclaration typée de la table de
  capture, `v4l2_request_afbc_display_match()`, `v4l2_request_afbc_select()`),
  l'enregistre dans `libavcodec/Makefile` `HEADERS`, et remplace la boucle
  d'énumération de `v4l2_request.c` par un appel au helper. Le nom de type
  `struct v4l2_request_capture_pixelformat` remplace la structure anonyme, sans
  duplication de la table.
- `pkgs/ffmpeg-v4l2request/test-afbc-selection.c` inclut **le même header** et
  exécute la matrice ci-dessus. Check Nix : `checks.<system>.afbc-selection`.
- `nix build .#checks.x86_64-linux.afbc-selection` : **vert**, sortie :
  `P010 before AS01 -> AS01`, `AS01 before P010 -> AS01`, `P010 only ->
  linear`, `AS12 only on 10 bits -> linear`, `NV12 only -> linear`, `no format
  -> linear`, `display == mode -> 1`, `coded padding ignored -> 1`,
  `different mode -> 0`, `no mode -> 0`.
- Checks `hwconfig`, `afbc-fourcc`, `afbc-hwdevice-opt` et `formatting` : verts.
  Le test Kodi complet reste à la CI aarch64 `49158658693`.
