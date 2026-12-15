# Contrat de sélection AFBC Kodi ↔ FFmpeg

État : **implémenté et mesuré** au 2026-12-09, commits Kodi/FFmpeg `1fc1e7b`
(K), `6474daf` (K2) et `2ba0e71` (K2b). Patchs sources :

- `pkgs/kodi/patches/0013-drmprime-afbc-mode-par-flux.patch` ;
- `pkgs/ffmpeg-v4l2request/patches/0005-v4l2-request-afbc-mode-par-flux.patch`.

Ce contrat doit rester valable quel que soit l'ordre de `cedrus_formats[]` et
indépendamment de `V4L2_REQUEST_AFBC=0` exporté par l'unité kiosque.

## 1. Décision, une seule fois et à un seul endroit

Kodi décide, par flux, si la sortie sera affichée **1:1** sur le mode courant.
Si oui, il publie un mode `afbc_mode`. FFmpeg n'essaie AFBC que pour ce mode ;
sinon il conserve le chemin linéaire.

Le noyau expose les formats ; il ne choisit jamais AFBC à la place du
userspace. Il ne doit pas non plus être modifié pour masquer P010 afin de
« forcer » AFBC : une telle modification casserait les chemins de repli.

## 2. Transport du mode par flux

Dans `CDVDVideoCodecDRMPRIME::Open()` (Kodi 0013) :

1. `CDRMUtils::GetVideoMode(width, height)` retourne le mode CRTC courant
   (`m_mode->hdisplay`, `m_mode->vdisplay`).
2. Kodi compare ce mode à `hints.width`/`hints.height`, i.e. la taille du flux
   connue du lecteur, seulement si ces deux champs sont strictement positifs.
3. S'ils sont égaux, Kodi ajoute `afbc_mode=WxH` à un `AVDictionary`
   `deviceOpts` nouveau pour cet `Open()`, journalise `AFBC 1:1, stream size
   matches mode WxH`, puis crée le hwdevice avec
   `av_hwdevice_ctx_create(&m_pCodecContext->hw_device_ctx, ..., deviceOpts, 0)`.
4. Le dictionnaire est libéré avec `av_dict_free`. Rien n'est partagé entre
   deux flux : chaque `Open()` possède son propre contexte hwdevice.

FFmpeg lit la clé dans `drm_device_create()` (`libavutil/hwcontext_drm.c`),
valide `WxH` et duplique la chaîne dans `AVDRMDeviceContext.afbc_mode`.
`drm_device_free()` libère cette chaîne. Le check CI
`afbc-hwdevice-opt` exécute `av_hwdevice_ctx_create(..., afbc_mode=...)` avec
`device=NULL` : il vérifie le transport, **pas** le choix du format.

## 3. Taille affichée contre taille codée

Le mode CRTC porte la taille affichée. Or HEVC arrondit l'image codée au CTU :

| Affiché | Codé HEVC usuel |
|---|---|
| 1920×1080 | 1920×1088 |
| 3840×2160 | 3840×2176 |

La comparaison originelle `avctx->coded_width == mode_width` et
`coded_height == mode_height` était donc fausse dans le cas usuel : le mode
3840×2160 ne rencontrait jamais un coded 3840×2176. La décision utilise
maintenant :

```c
display_width  = avctx->width  > 0 ? avctx->width  : avctx->coded_width;
display_height = avctx->height > 0 ? avctx->height : avctx->coded_height;
```

`avctx->width/height` est la taille SPS moins la conformance window, donc la
taille scannée par le lecteur. Les valeurs `coded_*` restent utilisées pour le
`S_FMT` : le tampon du pilote contient bien le padding. Il ne faut pas écrire un
`S_FMT` à 2160 lignes si le coded en contient 2176.

**Risque connu** : si la conformance window a `crop_top > 0`, FFmpeg et Kodi
0007 doivent recadrer de la même façon. Voir [bruit-et-offset.md](bruit-et-offset.md).

## 4. Veto `V4L2_REQUEST_AFBC`

Le mode publié par flux est **autoritaire**. `v4l2_request_afbc_vetoed()` ne
s'applique qu'au repli `V4L2_REQUEST_AFBC_MODE`, c'est-à-dire quand aucune
information par flux n'existe. L'unité kiosque exporte `V4L2_REQUEST_AFBC=0` ;
l'ancien veto absolu neutralisait donc silencieusement la décision Kodi.

Ce comportement est voulu : une variable d'environnement globale ne doit pas
désactiver une capacité décidée pour un flux précis. Pour diagnostiquer en
CLI, utiliser `env -u V4L2_REQUEST_AFBC` et le mode env.

## 5. Table de formats et boucle AFBC

La table `v4l2_request_capture_pixelformats[]` mélange formats linéaires
(NV12, P010, etc.) et formats AFBC (`AS01`, `AS12`). Le champ `.afbc` est donc
obligatoire pour distinguer les deux classes.

La boucle d'énumération AFBC dans `v4l2_request_select_capture_format()` doit :
- énumérer les formats de capture du pilote via `VIDIOC_ENUM_FMT` ;
- ne considérer que les entrées de table dont `.afbc` est non nul ;
- appliquer le filtre de profondeur (`DRM_FORMAT_YUV420_10BIT` pour AS01),
  puis la décision 1:1 ;
- appeler `S_FMT` avec le format AFBC ;
- relire le format effectivement négocié.

Défaut corrigé par `2ba0e71` : la boucle acceptait aussi P010, car
`v4l2_request_format_allowed()` retournait 1 pour les entrées non-AFBC. Avec le
noyau E, P010 est énuméré avant AS01 ; FFmpeg choisissait donc P010 tout en
loguant `AFBC requested`. C'est pourquoi `6474daf` seul ne suffisait pas sur
le banc alors que `needed=1` était correct en gdb.

## 6. Format négocié, jamais format demandé

`VIDIOC_S_FMT` peut ajuster le format plutôt que d'échouer. Après la demande,
FFmpeg appelle `v4l2_request_get_capture_format()` et compare : si le pilote a
conservé P010 au lieu d'AS01, il journalise `driver kept P010 instead of AFBC
AS01` et reste sur le chemin linéaire.

Sans cette relecture, le descripteur DRM serait construit avec un modifier
AFBC sur un tampon linéaire. Le log de demande ou le retour 0 de `S_FMT` ne
sont donc pas des preuves d'AFBC.

## 7. Preuves attendues par chemin

**Chemin AFBC 1:1 :**

- `selecting AFBC capture format AS01` puis `pixelformat=AS01` ;
- Kodi `Create format=0x30315559` (`YU10`), modifier AFBC,
  `linear10=false`, `findPlane=true` ;
- Kodi `Map fourcc=0x30315559 ... planes=1 modifier=0x800000000000061` ;
- framebuffer vidéo actif et `CTL` cohérent (`ff000015` observé en 1:1).

**Chemin linéaire attendu :**

- 1080p HEVC 10 bits : P010 (`0x30313050`), 2 plans ;
- 720p/1080p et 4K H.264 8 bits, 4K HEVC 8 bits : NV12 (`0x3231564e`),
  2 plans.

Si le flux n'est pas 1:1 avec le mode, P010/NV12 est volontaire, pas une
régression : le scaler AFBC n'est pas présumé correct.
