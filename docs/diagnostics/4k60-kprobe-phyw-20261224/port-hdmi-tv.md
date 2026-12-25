# Test changement de port HDMI du TV — 2026-12-25 03:41–03:49

Conditions identiques entre les deux ports : `9sw2rjj6…/Image` + init
`1wx1zzag…` (`0x1a7c` relu), `video=HDMI-A-1:3840x2160@60`, clip
`2160p-hevc10-50fps.mp4` en boucle, même câble.

| | Port A (d'origine) | Port B |
|---|---|---|
| `0x06` / `STAT0` | `0x1a7c` / `0xf3` | `0x1a7c` / `0xf3` |
| `status0` SCDC | `0x03` (CH0 lock seul) | `0x03` (CH0 lock seul) |
| erreurs 15 bits (ch0/ch1/ch2) | 0 / 6→28 / 21→105 | 0 / 11→22 / 23→88 |
| `PHY PLL failed to lock` / fautes IOMMU | 0 / 0 | 0 / 0 |
| EDID | VSDB 340 MHz + HF-VSDB 600 MHz, SCDC Present | **identique** (`cmp` = IDENTIQUES) |
| Verdict visuel | « Strié comme avant » | **« Strié comme avant »** |

**Conclusion** : le changement de port n'apporte rien — mêmes EDID, même
`status0=0x03`, taux d'erreurs CH1/CH2 comparables, mêmes stries. Le défaut
n'est pas propre à un port du TV ; la prochaine distinction utile est
l'image constructeur Orange Pi BSP 5.4 (logiciel vs matériel / couple
carte+câble+TV). `.28` restaurée sur `x0h08yd8…` `@30`, Kodi actif, 0 faute.
