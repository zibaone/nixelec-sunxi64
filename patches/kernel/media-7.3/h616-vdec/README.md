# Série h616-vdec — PR armbian/build#11321

Patches repris tels quels de la PR [armbian/build#11321][pr], tête
`SomeComputerGuy/build`, branche `pr2/feat/sunxi-h616-vdec-spec`, commit
`d0add09fd29a06af543b39565205af3327945b7` (2026-12-09). Ils reprennent le
travail Cedrus H616 de Jernej Skrabec (`h616-cedrus`, `h616-mpeg4`) et les
correctifs d'Arun Iyengar.

[pr]: https://github.com/armbian/build/pull/11321

- `series` : ordre exact du `series.conf` de la PR (lignes 800-857), à
  conserver pour un rebasage. L'ordre de build, lui, est dans
  `../series` (bloc `h616-vdec/` puis DI300).
- Base : Linux 7.3.6 + série Armbian 7.3 (743 patches), la même que
  `nixbian.metadata` ; aucun patch de cette série n'est déjà dans la base.
- H.265 AFBC : `Add-P010-output-for-10-bit-VP9-and-H-265` câble la sortie
  10 bits et l'AFBC, `keep-8-bit-H-265-AFBC-...` laisse AS12 derrière les
  formats linéaires, `reconstruct-10-bit-pictures-into-AFBC-for-P010-output`
  met la reconstruction/référence en AFBC (60 fps en 4K50 Main10 au lieu de
  24), `report-the-H-265-AFBC-picture-offset-...` publie le `top = 4` dans
  le rectangle compose, `enumerate-the-coded-frame-sizes` et
  `filter-ENUM_FMT-like-the-format-lookup` rendent l'énumération conforme.
  AS01 reste exposé pour HEVC (`src_format = V4L2_PIX_FMT_HEVC_SLICE`,
  `depth = 10`) ; la capture AFBC reste opt-in par `S_FMT`/`ENUM_FMT`.
- Application : 59 des 61 patches de `../series` passent en `git apply`
  propre ; les deux `reset-the-VE` demandent un fuzz 2 parce que
  `patches/kernel/cedrus-wait-dst-fences.patch` (vendor, appliqué avant)
  décale `cedrus_dec.c`. Aucun rejet.
- Licence : GPL-2.0, auteurs d'origine conservés dans chaque patch.

Ne pas renommer les fichiers : les noms et l'ordre sont ceux de la PR, ce
qui permet de rejouer un `gh api .../h616-vdec` et de comparer.
