# Image constructeur Linux 5.4 — 4K60 impossible (2026-12-25)

SD `Orangepizero3_1.0.0_ubuntu_jammy_desktop_xfce_linux5.4.125.img` (SHA-256
vérifié, archive officielle Orange Pi), bootée sur `.28` via UART
(`picocom 115200`, `console=ttyAS0,115200`, shell `orangepi`, `sudo`
protégé par mot de passe → `/sys/class/disp/disp/attr/sys` et `/dev/mem`
inaccessibles sans élévation).

- Kernel `5.4.125`, `/boot/orangepiEnv.txt` : `disp_mode=1080p60`,
  `fb0_width=1920`, `fb0_height=1080` ; U-Boot « Set fb0_width to 1920 ».
- `fb0/modes` = `U:1920x1080p-0`, `xrandr` min/courant/max = `1920x1080`.
- Manuel officiel Orange Pi Zero 3 v1.1 §3.9.3 : valeurs `disp_mode` de
  `480i` à `1080p60`, et « *Linux systems currently do not support 4K
  resolution* ».

**Conclusion** : l'étape 2 (image constructeur Linux 5.4 à 594 MHz) telle que
proposée ne peut pas être exécutée. Pour une comparaison constructeur il faut
l'image **Android 12 TV** (HDMI 2.0a, probablement 4K60) ; une image Linux 6.1
donnerait une baseline logicielle indépendante plus proche de notre 7.3.6. Le
câble (un seul disponible) reste non testé. `.28` à restaurer sur `x0h08yd8… @30`.
