# AFBC H616/H618 — contrat, tests et validation

Documents de travail pour la lecture 10 bits AFBC sur H618 (Kodi GBM, FFmpeg
`v4l2-request`, noyau cedrus). État au **2026-12-09**, banc Orange Pi Zero 3
`192.168.1.28`. Ils complètent `../drm-2026-port.md` et le rapport E de
`patches/kernel/media-7.3/h616-vdec/` (dépôt `nixelec-sunxi64`).

## Documents

- [Contrat de sélection AFBC Kodi ↔ FFmpeg](contrat-kodi-ffmpeg.md) — règle
  1:1, transport `afbc_mode`, tailles affichée/codée, table `.afbc`, veto et
  repli, lecture du format négocié.
- [Tests de la sélection AFBC](tests-selection.md) — refactor proposé en
  fonction pure, matrice de cas et intégration CI (à implémenter).
- [Procédure de validation sur banc](validation-banc.md) — différence entre
  replay diagnostique et mesure validée, preuves à collecter, résultats du
  2026-12-09.
- [Bruit, offset de 4 lignes et comparaison de frames](bruit-et-offset.md) —
  méthode pour localiser un défaut avant de toucher FBD/VSU.
- [Intégration des patchs et CI](integration-patchs-ci.md) — édition des
  patchs par `git format-patch`, synchronisation lock/cache et suivi de la PR
  Armbian #11321.

## État mesuré

| Élément | Référence | État |
|---|---|---|
| Noyau E (58 patches PR Armbian #11321) | `36f45db`, CI `48319247654` | compilé, cache poussé, AS01 exposé |
| K2 — taille affichée, veto, vérif `S_FMT` | `6474daf`, CI `48324368001` | vert, insuffisant seul |
| K2b — boucle d'énumération limitée à `.afbc` | `2ba0e71`, CI `48349544177` | vert, corrige le P010 rémanent |
| P0 — sélection AFBC testable | `4c41c97`, CI `49158658693` | vert x86/aarch64, bumpé puis déployé |
| P3 — sonde VP9 10 bits (`0007`) | `1e93c47`, CI `49183830487` | vert, VP9 4K10 DRMPRIME/AFBC validé sur `.28` |
| Branche F / toplevel | `0f17d9b`, `f6phx8py…` | déployé sur `.28`, AFBC 1:1 conservé, Yatse actif |
| 4K50 HEVC Main10 AFBC 1:1 | `Create 0x30315559`, `findPlane=true` | validé en logs/plans |
| Fluidité Kodi 4K50 Main10 | 50 fps contenu | après 0015 : 29,5 commits/s, 34,8 fps décodage, 0 timeout (avant 15 / 30 / 150 timeouts) |
| Fluidité Kodi 1080p 8 bits | 30 fps contenu | 30 fps décodage, rendu GLES |
| Bruit dans le rectangle gris | tramage identique dans les sources 8 et 10 bits | H1 confirmé, motif de mire |
| VP9 4K10 | `0007` + noyau E | corrigé : DRMPRIME/AFBC, `speed=1`, `CTL=ff000015` |

## Règles de preuve

Un log `AFBC requested` ne prouve pas l'AFBC. Preuves attendues ensemble :

1. FFmpeg : `selecting AFBC capture format AS01` puis `pixelformat=AS01`
   effectivement négocié.
2. Kodi : `Create format=0x30315559` (`YU10`), modifier AFBC
   `0x800000000000061`, `linear10=false`, `findPlane=true`.
3. Kodi : `Map fourcc=0x30315559 3840x2160 planes=1 modifier=0x800000000000061`.
4. DRM : framebuffer vidéo actif, `CTL` cohérent (ex. `ff000015` en 1:1),
   `commit_failed=0`, puis contrôle visuel.

Les identifiants de plans DRM changent à chaque boot : ne jamais figer un
numéro de plan dans une mesure.
