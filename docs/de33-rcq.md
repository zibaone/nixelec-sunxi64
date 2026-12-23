# DE33, FBD et RCQ — périmètre des preuves

## Périmètre

Cette note distingue le moteur H616 DE33 utilisé par les cartes H618 des
moteurs v35x qui disposent d'un chemin RCQ. Les particularités du
`vblank_quirk` des v35x ne s'appliquent pas automatiquement au H616.

## FBD et double buffering

Le bloc FBD du DE33 est à l'offset `0x5000` dans le canal. Il n'appartient
pas au jeu de registres de couche basculé par `GLOBAL_DBUFF` : une écriture
de `LADDR`/`HADDR` en pleine trame peut changer l'adresse de lecture pendant
le balayage. `wait_vblank=Y` est le chemin lent de référence. Le latch v1/v2
est limité au flip « même configuration statique, nouvelle adresse ».

## TCON H616 et `vblank_quirk`

Avec `latch=Y` et sans `vblank_delay`, le handler TCON renvoie
`IRQ_WAKE_THREAD` avant le bloc de lecture de position et avant
`engine->ops->vblank_quirk()`.

Sur la base 7.3.6 réellement compilée (833 patchs), `sun8i_engine_ops`
contient bien `.vblank_quirk = sun8i_mixer_vblank_quirk` et le TCON
l'appelle. La configuration `sun50i_h616_mixer0_cfg` ne pose pas
`uses_rcq`, donc la fonction sort immédiatement : le retour anticipé
supprime un appel sans effet sur H616 DE33, mais court-circuite la lecture
du scanout utilisée pour les diagnostics. Ne pas généraliser aux v35x/RCQ.

## Verrou regmap

Le regmap MMIO est `fast_io` : il utilise un spinlock acquis par
`spin_lock_irqsave` (`regmap.c`), pas un mutex. Il n'y a donc pas de
risque de deadlock par mutex en hard IRQ. Le handler reste threadé pour
garder l'IRQ primaire courte et garantir l'ordre « adresse FBD écrite ⇒
event de flip publié », et pour traiter toutes les couches armées.

## Contrat du latch

- Désactivé par défaut (`latch=N`).
- Configuration FBD statique identique, nouvelle adresse DMA uniquement.
- Toute modification de configuration passe par le chemin lent, avec
  `wait_vblank` **ou** `latch` actif (`afbc_wait_vblank || afbc_latch`).
- La clé de configuration FBD (`fmt_seq`, `vendor_align`, `ovl_src`,
  `in_fmt`, `sbs`, `color_bsp`) et `bg_color` sont mémorisées **par couche**
  dans `afbc_cache` ; `latch_ok` les compare explicitement. Le cache n'est
  mis à jour qu'après la programmation complète des registres statiques.
- Transition AFBC → linéaire : `sun50i_afbc_disable()` explicite dans la
  branche linéaire de `sun8i_vi_layer_atomic_update()`.
- État d'armement par couche (`afbc_cache`), pas global.
- Le vblank n'est publié qu'après programmation de toutes les adresses.

Le contrat ne couvre ni les changements de format/crop, ni les cas RCQ.

## Paramètres de diagnostic

Les paramètres (`wait_vblank`, `latch`, `vendor_align`, `ovl_src`,
`rewrite_always`, `vblank_work`, etc.) restent en `0644` : lecture pour tous,
écriture pour le propriétaire (root), afin de permettre les comparaisons A/B
sans reconstruire ni redémarrer le noyau. Ce ne sont pas des mécanismes de
sécurité ; les compteurs qui ne nécessitent aucune écriture restent en
lecture seule.

`vblank_work` est exposé pour comparer deux stratégies, mais
`drm_vblank_work_schedule(..., 0, false)` s'exécute immédiatement : ce
n'est pas une attente de vblank équivalente à `wait_vblank`.

## Critère de validation

Application propre, compilation et compteurs sans faute ne prouvent pas
l'intégrité de l'image. Le latch n'est considéré comme livré qu'après
observation d'un flux AFBC animé, en particulier sur les dernières lignes,
avec une mire comportant des aplats contrastés, des bandes mobiles et un
contour sur le bord inférieur. À ce jour le verdict visuel manque : les
mesures de débit ne le remplacent pas.
