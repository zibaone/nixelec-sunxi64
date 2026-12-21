# gui_trace — instrumentation DE33 GUI/blender

> Statut : **préparée, non compilée, non déployée** (2026-12-21). Patch
> `0006-drm-sun4i-gui-trace.patch`, branche `diag/gui-trace-20261221`.

## Objet

Trier l'origine des stries continues observées quand l'OSD est affiché pendant
une lecture, sur DE33/H618. Les mesures déjà faites écartent le reset IOMMU et
le latch FBD : le symptôme est identique en AFBC 4K10 et en NV12 linéaire,
avec `latch=N`/`Y` sans changement.

L'instrumentation enregistre les écritures MMIO des couches UI et du blender,
avec la numéro de ligne TCON relevé au moment de l'écriture. Elle ne modifie
aucun registre et n'ajoute aucun `printk` dans le chemin critique quand elle
est désactivée.

## Activation

Le paramètre est `gui_trace`, désactivé par défaut (`N`). Selon
`CONFIG_DRM_SUN4I`, il est exposé sous :

```
/sys/module/sun4i_drm/parameters/gui_trace        # si sun4i-drm est un module
```

À confirmer après compilation. Lecture du tampon circulaire (512 entrées) :

```
echo Y > /sys/module/sun4i_drm/parameters/gui_trace
cat /sys/kernel/debug/dri/0/gui_trace > /run/gui-trace-avant.txt
# ouvrir l'OSD / naviguer dans le menu
cat /sys/kernel/debug/dri/0/gui_trace > /run/gui-trace-osd.txt
echo N > /sys/module/sun4i_drm/parameters/gui_trace
```

Chaque ligne du dump contient : `seq`, `ts_ns`, `line`, `kind`, `chan`, `ovl`,
`reg`, `val`. `kind=0` est une couche UI, `kind=1` le blender. La ligne TCON
est lue avant le retour anticipé du handler latch, donc disponible même avec
`latch=Y`.

## Ce que le dump peut trancher

- Si des écritures UI/blender tombent dans la zone active (ligne hors blanking)
  exactement quand l'OSD est affiché, cela confirme la piste de recomposition
  DE33 sans shadow/DBUFF.
- Si aucune écriture ne suit l'ouverture de l'OSD, chercher ailleurs.

## Limites

- Le tampon tourne : 512 entrées maximum, sans horodatage matériel externe.
- Ce dump ne dit rien de l'image réelle : le contrôle visuel reste à l'opérateur.
- Aucune compilation, CI, signature ou validation matérielle n'a été faite
  pour ce patch.
- Le paramètre doit rester `N` en production ; cette instrumentation n'est pas
  un correctif.
