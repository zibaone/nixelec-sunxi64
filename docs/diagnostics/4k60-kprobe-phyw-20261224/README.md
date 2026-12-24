# Trace kprobe `dw_hdmi_phy_i2c_write` — 2026-12-24 (`.28`, `1wx1zzag…`)

Objectif : vérifier si `0008-drm-sun4i-hdmi-phy-bsp-tables.patch` (`86cab9d`)
atteint réellement le registre PHY `0x06` à 594 MHz.

## Signatures dans les noyaux bootés

```
x0h08yd8… : K=/nix/store/ni9qnh6d…/Image   new(593,4 MHz 0x1a40)=0  old(594 MHz 0x1a40)=1
1wx1zzag… : K=/nix/store/9sw2rjj6…/Image   new(593,4 MHz 0x1a40)=1  old(594 MHz 0x1a40)=0
```
`0008` est bien compilé dans `1wx1zzag…`. Scan byte-level de `9sw2rjj6…/Image` :
- `0x1360278` : `c0 90 5e 23 00 00 00 00 40 1a 03 00 4c 3b 03 00 64 5a 03 00` (= 593 400 000 → `0x1a40`, suivi du sentinelle `ff ff ff ff`),
- `0x1360290` et `0x13604a0` : `80 b8 67 23 00 00 00 00 7c 1a 03 00 4c 3b 03 00 64 5a 03 00` (= 594 000 000 → `0x1a7c`, 2 occurrences, chacune suivie du sentinelle).

## Kprobe

```
echo 'p:phyw dw_hdmi_phy_i2c_write data=$arg2:x16 addr=$arg3:x8' > /sys/kernel/tracing/kprobe_events
```
- `blank/unblank` (`fb0/blank` 4→0) : **0 écriture** (`count=0`) → le blank ne reconfigure pas le PHY.
- Passe à 30 Hz + deux HPD (`irq/301-6000000-82`) : 3 × 9 écritures avec `data=0x40 addr=0x6`, `0x8039@0x9`, `0x22b@0xe` (valeurs 297 MHz), suivies de `PHY PLL failed to lock`.
- Passe à 60 Hz (`modetest -s 68@66:3840x2160-60 -d`) : 3 × 9 écritures avec **`data=0x1a40 addr=0x6`**, `0x8029@0x9`, `0x8a@0xe`, `0x10@0x10`, `0x0@0x13`, `0x6@0x17`, `0x0@0x19`, `0x8000@0x5`, `0x3@0x15`.

Voir `trace-phyw-30.txt`, `trace-phyw-60.txt`, `phyregs-60.txt`.

## Conclusion

Le pilote **n'écrit jamais `0x1a7c`** : à 594 MHz il écrit `0x1a40` (ligne 593,4 MHz de la table patchée) alors que `cur_ctr`/`phy_config` prennent les valeurs 594 MHz (`0x10`, `0x8029`, `0x008a`). L'hypothèse « bits 2–5 non relisibles » est écartée (ce sont les données écrites qui valent `0x1a40`). Le verdict antérieur « `86cab9d` testé → Strié comme avant → réfuté » est **retiré** : le patch n'a jamais atteint le PHY. On est dans la ligne 2 du tableau Claude (« le pilote choisit une autre ligne que prévu ; tracer la sélection de table »). `essai` est suspendu jusqu'à observation de `0x1a7c` dans la trace.

État : `.28` sur `1wx1zzag…` `@60`, Kodi arrêté, kprobe retirée, `STAT0=0xF3` ; 7 `PHY PLL failed to lock` cumulés pendant les changements de mode de la session.
