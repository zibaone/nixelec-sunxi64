# Trace kprobe `dw_hdmi_phy_i2c_write` — 2026-12-24 (`.28`, `1wx1zzag…`)

Objectif : vérifier si `0008-drm-sun4i-hdmi-phy-bsp-tables.patch` (`86cab9d`)
atteint réellement le registre PHY `0x06` à 594 MHz.

## Signatures dans les noyaux bootés

```
x0h08yd8… : K=/nix/store/ni9qnh6d…/Image   new(593,4 MHz 0x1a40)=0  old(594 MHz 0x1a40)=1
1wx1zzag… : K=/nix/store/9sw2rjj6…/Image   new(593,4 MHz 0x1a40)=1  old(594 MHz 0x1a40)=0
```
`0008` est compilé dans `9sw2rjj6…`. Scan byte-level de `9sw2rjj6…/Image` :
- `0x1360270` : `c0 90 5e 23 00 00 00 00 40 1a 03 00 4c 3b 03 00 64 5a 03 00`
  (= 593 400 000 → `0x1a40`), **suivi à `0x1360288` de**
  `80 b8 67 23 00 00 00 00 7c 1a 03 00 4c 3b 03 00 64 5a 03 00`
  (= 594 000 000 → `0x1a7c`, présent 2 fois au total, H616 et H6),
  puis du sentinelle `~0UL`. (Correction : une note antérieure disait à tort
  que la ligne 593,4 était suivie du sentinelle.)

**Correction décisive (build-id)** : le noyau réellement en mémoire pendant
cette trace était **`ni9qnh6d…` (l'ancien, sans `0008`)**, pas `9sw2rjj6…` :
`build-id=/sys/kernel/notes = 3bc36dacc6670646357cf9e15c8b2684972d1b22`
→ 1 occurrence dans `ni9qnh6d…/Image`, 0 dans `9sw2rjj6…/Image`.
`extlinux.conf` avait `LINUX ../nixos/ni9qnh6d…-Image` et `APPEND
init=/nix/store/1wx1zzag…/init` (seul le hash `init=` avait été remplacé à la
main) ; `/run/booted-system/kernel` déduit le noyau de la génération `init`
et indiquait à tort `9sw2rjj6…/Image`. La trace `0x1a40` est donc cohérente
avec le code : **elle n'a pas testé `0008`**.

## Kprobe

```
echo 'p:phyw dw_hdmi_phy_i2c_write data=$arg2:x16 addr=$arg3:x8' > /sys/kernel/tracing/kprobe_events
```
- `blank/unblank` (`fb0/blank` 4→0) : **0 écriture** (`count=0`) → le blank ne reconfigure pas le PHY.
- Passe à 30 Hz + deux HPD (`irq/301-6000000-82`) : 3 × 9 écritures avec `data=0x40 addr=0x6`, `0x8039@0x9`, `0x22b@0xe` (valeurs 297 MHz), suivies de `PHY PLL failed to lock`.
- Passe à 60 Hz (`modetest -s 68@66:3840x2160-60 -d`) : 3 × 9 écritures avec **`data=0x1a40 addr=0x6`**, `0x8029@0x9`, `0x8a@0xe`, `0x10@0x10`, `0x0@0x13`, `0x6@0x17`, `0x0@0x19`, `0x8000@0x5`, `0x3@0x15`.

Voir `trace-phyw-30.txt`, `trace-phyw-60.txt`, `phyregs-60.txt`.

## Conclusion (corrigée après build-id)

La trace `0x1a40` a été prise avec **l'ancien noyau `ni9qnh6d` en mémoire**
(build-id ci-dessus), donc elle est cohérente avec l'absence de `0008` et
**ne teste pas `86cab9d`**. Le verdict antérieur « `86cab9d` testé → Strié
comme avant → réfuté » reste **retiré** : il faut booter réellement
`9sw2rjj6…/Image` (ligne `LINUX` + `INITRD`) puis retracer pour observer
`data=0x1a7c addr=0x6`. Par ailleurs `blank/unblank` ne déclenche **aucune**
écriture PHY (kprobe muet), ce qui invalide les 180 cycles comme test de
reconfiguration ; les passes 30 Hz + HPD (`irq/301-6000000-82`) écrivent les
valeurs 297 MHz et produisent `PHY PLL failed to lock` (7 cumulés sur la
session), défaut distinct à suivre indépendamment de 594 MHz.
`mesure-4k60.sh essai` reste suspendu.

## Après boot réel de `9sw2rjj6…/Image` (trace `trace-phyw-real9sw.txt`)

En alignant `LINUX ../nixos/9sw2rjj6…-Image` + `APPEND init=/nix/store/1wx1zzag…/init`,
le noyau avec `0008` tourne réellement :
- `cfg: clk=594000000` → **`phyw: data=0x1a7c addr=0x6`**, `0x10@0x10`,
  `0x8029@0x9`, `0x8a@0xe`, `0x6@0x17`, `0x0@0x19`, `0x8000@0x5`, `0x3@0x15` ;
- relecture **`0x06 = 0x1a7c`** (`raw=0x7c1a`) ;
- 3 passes `cfg: clk=297000000` → `data=0x40 addr=0x6`, avec
  `PHY PLL failed to lock` cumulés à 5 pendant les changements de mode/HPD
  (défaut distinct à 297 MHz, valeurs identiques avec/sans `0008`).

La prédiction de Claude est confirmée : `0008` écrit bien `0x1a7c` dès que le
noyau compilé est effectivement booté. `86cab9d` peut maintenant être évalué
sur la fiabilité du verrouillage avec `mesure-4k60.sh essai` (5 boots par
génération en alternant).

## Test visuel Kodi 4K60 avec `0x1a7c` (2026-12-25, `visuel-kodi-4k60-0x1a7c.txt`)

Protocole Claude : contrôles avant/après lecture (`0x06`, `STAT0`, `dmesg`),
verdict visuel, puis SCDC deux fois si strié avec `STAT0` bit 0 = 1.
`LINUX`/`init` cohérents, `@60`, `0x06=0x1a7c`, `STAT0=0xf3`, 6
`PHY PLL failed to lock` avant et après (0 nouveau), 0 faute IOMMU.
Clip `2160p-hevc10-50fps.mp4` + OSD/volume → verdict **« Strié comme avant »**.
SCDC pendant la lecture : `status0=0x03` (`CLOCK_DETECT | CH0_LOCK`, CH1/CH2
non lockés), erreurs 15 bits ch0=0, ch1=23→138→21, ch2=19→26→90 (canaux
valides). **Conclusion : `0008` atteint bien le PHY mais ne corrige pas les
stries ; corriger le MPLL seul ne suffit pas.** Aucune promotion ; le 4K@30
livré reste intact.

État : `.28` sur `1wx1zzag…` `@60`, Kodi arrêté, kprobe retirée, `STAT0=0xF3` ; 7 `PHY PLL failed to lock` cumulés pendant les changements de mode de la session.
