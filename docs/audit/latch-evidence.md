# Pièces d'audit — latch FBD DE33 (20/12/2026)

Branches publiques : `fbd-latch-final` (tip `a21ee52`, porte `dev-h618-4k`
`4e8665b` + le patch `0004-drm-sun4i-fbd-address-latch.patch`) et
`dev-h618-4k`. Le bump consommateur (`HavenOS`, GitLab privé) n'est pas
consultable ici : commit `920d2a4`, `nixelec` = `a21ee52`, `nixpkgs_4` =
`cd4ea8d57de16f4810bc5f14207bac45fbf19f67`. Les deux bancs ont booté ce bump.

## Base de compilation exacte

- Source noyau 7.3.6 : dérivation `d63igikswyfsa5kk4w2vgd6mmsihxm13-linux-1a03888.drv`.
- `nix eval --json .#packages.aarch64-linux.kernel-sunxi64-media-afbc.patches`
  donne **833 entrées** (série Armbian, 58 patchs cedrus de la PR Armbian
  #11321, série AIC8800 restaurée, AFBC, latch). Application sur la source
  vierge avec `patch -p1 --forward --batch` : **832 appliqués, 0 rejet**.
- Le patch latch s'applique avec `--fuzz=0` sur cette base.
- Noyaux : `aakxmdbwh66d468jabr5fyczx6akwpyk` (Zero 3) et
  `jmcd0qy086sapmickhblmhpk8khc0zh0` (H96 #2). Tous les outputs (`out`,
  `modules`, `dev`) sont au cache `nixelec.cachix.org` (narinfo 200).

## CI

- `50040321909` : rouge sur `strncpy` dans le pilote AIC8800 activé par une
  branche concurrente — aucun fichier du latch dans l'erreur.
- `50055878162` : vert après relance (base avant la série WiFi).
- `50043639524` : **vert** sur le tip final. `sun4i_crtc.o`, `sun4i_tcon.o`,
  `sun50i_afbc.o` compilent sans erreur ni warning ; `Push to the cache` vert.

Les instantanés `snapshots/` sont les cinq fichiers tels qu'ils existent
**après** application des 833 patchs ; ils permettent de lire les fonctions
complètes (`sun4i_tcon_handler`, `sun4i_crtc_atomic_begin/flush`,
`sun50i_afbc_atomic_update`) sans reconstruire la base.

## Mesures faites depuis l'audit initial

A/B `wait_vblank` sur `.28`, clip 2160p HEVC10 50 fps en boucle, 6 fenêtres
Y N N Y Y N : `ADDFB2/s` ~28,8 en `Y` contre ~48,4 en `N`, IRQ cedrus ~49/s,
0 faute, plan YU10 + modifier AFBC présent.

A/B `latch` sur `.28`, 4 fenêtres `latch:wait` = `N:Y Y:Y Y:N N:Y` :

| latch | wait | ADDFB2/s | ATOMIC/s | decode/s | faults |
|---|---|---|---|---|---|
| N | Y | 28,7 | 58,1 | 48,7 | 0 |
| Y | Y | 34,8 | 71,2 | 49,0 | 0 |
| Y | N | 48,3 | 116,8 | 48,8 | 0 |
| N | Y | 28,9 | 58,5 | 48,7 | 0 |

Toutes fenêtres valides (YU10), `speed=1`, paramètres restaurés à `N/Y`.
Lecture : le gain maximal est `latch=Y` + `wait=N` (~48 commits/s, au niveau
du decodeur) ; **le verdict visuel (bas d'image, stries) manque encore** : une
capture du plan AFBC n'est pas possible par les outils disponibles.

`.23` : même gen déployée, rebooté, `latch=N` présent, `wlan0` associé, 0
faute. A/B non mesurable : le clip 4K est downscalé sur le mode 1080p forcé,
le plan est `XR24` linéaire (pas de `YU10`), donc le prérequis du script
échoue. Aucun clip 10 bits 1080p dans le jeu d'échantillons.

## Correctif #71 (rafales IOMMU)

`.28` : 3/3 à 0 faute (07:52, 07:53, 07:55), 152 fautes avant correctif.
`.23` : 3/3 à 0 faute (09:35, 09:36, 09:38) sur la génération `g34slnz…`,
puis 1 essai à 0 faute sur la génération finale `8y8i6ri…`. L'affirmation
« pas mesuré sur H96 » est périmée ; la ligne #71 du backlog de la branche
`dev-h618-4k` le dit déjà.

## État des points signalés

1. AFBC → linéaire sans `sun50i_afbc_disable()` : **vrai**, à corriger.
2. État du latch global et désarmement depuis n'importe quelle couche :
   **vrai**, à corriger (state par couche + chemin lent désarmé).
3. Handler TCON : avec `latch=Y`, le retour `IRQ_WAKE_THREAD` précède le bloc
   `Current scanout position` et l'appel `engine->ops->vblank_quirk()`. À
   trancher avec les instantanés ; H616 n'a pas le quirk `vblank_delay`.
4. Latch non validé : **périmé** côté compteurs (voir ci-dessus), toujours vrai
   côté verdict visuel. Sur le regmap : `fast_io` MMIO prend un spinlock, donc
   le risque d'IRQ préemptant un contexte process qui détient ce lock est réel ;
   le thread IRQ est une parade, pas un luxe.
5. `afbc_vblank_work` sans `module_param` : **vrai**, chemin inatteignable.
6. `spike/h618-4k-all` sans `0004-stop-mixer` : vrai ; branche de banc, pas
   une gen de flotte.
7. Deux patchs cedrus à `fuzz=2` : à revérifier sur la base reconstruite.
8. Hygiène (indentation de deux `switch`, variables globales, paramètres
   0644, lien `docs/de33-rcq.md` absent de cette branche) : vrai.
