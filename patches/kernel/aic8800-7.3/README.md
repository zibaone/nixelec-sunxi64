# Pilote WiFi AIC8800 pour la famille sunxi64 en 7.3

Ce répertoire porte un patch que la série Armbian **n'a pas** en 7.3, alors
qu'elle l'avait en 7.0.

- **Provenance** : `nixbian`, archive `sunxi-7.0`, fichier
  `patches.armbian/3401-net-wireless-backport-aic8800-sdio-v2025_0926_91c9dae5-mm2.patch`
  (produit par `src/armbian_extractor`, pas écrit à la main).
- **Pourquoi ici** : le modèle B veut que `nixbian` exporte la matière Armbian
  vanilla. Armbian a retiré ce backport de sa série 7.3, donc il n'a plus sa
  place dans l'export ; c'est un patch de **famille**, et la famille appartient
  à cette couche.
- **Mesure** : appliqué sans rejet ni fuzz sur l'arbre 7.3.6 + 743 patches
  Armbian (`patch -p1 --forward --dry-run` → code 0, 0 rejet, 136 fichiers).
- **Sans lui** : `sunxi-7.0-aic8800-kbuild/0001` câble
  `drivers/net/wireless/aic8800_sdio/Kconfig` dans le Kconfig de la famille,
  et `oldconfig` tombe en `can't open file …/aic8800_sdio/Kconfig` — constaté
  en CI le 2026-11-30 (run 46513316307, job « Noyau média »).

L'ordre compte : ce backport passe **avant** le patch de câblage kbuild.
