# ui_wait_vblank — commit du plan UI DE33 en début de trame

> Statut : **préparé, non compilé, non déployé** (2026-12-22). Patch
> `0007-drm-sun4i-ui-vblank.patch`, branche `fix/gui-vblank-20261222`.

## Constat

Les captures `gui_trace` sur le Zero 3 montrent que, sans lecture, le plan UI
est reprogrammé à des lignes TCON réparties sur toute la trame (28–2203 à la
première ouverture d'un menu, 58–2250 à la seconde), avec cinq écritures MMIO
séquentielles dont `TOP_LADDR` bascule entre deux buffers. Sur H616 DE33,
`GLOBAL_DBUFF` est sauté et `uses_rcq` est faux : le changement d'adresse en
pleine ligne active compose une même trame avec deux buffers différents.

En lecture établie, le chemin lent FBD attend déjà un vblank
(`wait_vblank=Y`) et les écritures UI retombent en lignes 6–25. Le correctif
applique la même attente au plan UI.

## Correctif

`sun8i_ui_layer_atomic_update()` attend un vblank via
`drm_crtc_wait_one_vblank()` avant l'activation, la désactivation ou les
écritures `ATTR/SIZE/OVL_SIZE/PITCH/TOP_LADDR`, **sauf si une couche vidéo
AFBC est déjà mise à jour dans le même commit** : le chemin lent FBD attend
déjà un vblank, et deux attentes sérialisées ont provoqué une perte de signal
HDMI (`j91zc2v…`) malgré `crtc-0 active=1`. Paramètre `ui_wait_vblank`,
**activé par défaut (`Y`)**, exposé sous
`/sys/module/sun8i_mixer/parameters/ui_wait_vblank` si le module est chargé.
`N` permet un A/B immédiat sans rebuild.

## Attente

- Compilation CI propre, puis mesure `gui_trace` : les lignes d'écritures UI
  doivent passer de 28–2250 à ~6–25.
- Contrôle visuel à l'ouverture d'un menu et au début de lecture.
- Le fait que le défaut ne réapparaisse pas à une ouverture récente n'est pas
  encore expliqué par ce seul correctif ; à réévaluer après mesure.
