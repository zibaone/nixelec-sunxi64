# gui_trace — instrumentation DE33 GUI/blender

> Statut : **compilée (CI `50797625223`), déjà déployée une fois sur le Zero 3,
> puis amendée pour lire la ligne TCON réelle ; cette révision n'est pas encore
> compilée ni déployée** (2026-12-21). Patch `0006-drm-sun4i-gui-trace.patch`,
> branche `diag/gui-trace-20261221`.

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
`reg`, `val`. `kind=0` est une couche UI, `kind=1` le blender. Le champ `line`
est désormais lu directement dans `SUN4I_TCON_CUR_FRM_LINE_REG` (0xfc) au
moment de chaque écriture tracée ; le regmap du TCON 0 est enregistré au bind.
La valeur mise en cache par l'IRQ vblank reste comme repli si le regmap n'est
pas encore disponible.

## Ce que le dump peut trancher

- Si des écritures UI/blender tombent dans la zone active (ligne hors blanking)
  exactement quand l'OSD est affiché, cela confirme la piste de recomposition
  DE33 sans shadow/DBUFF.
- Si aucune écriture ne suit l'ouverture de l'OSD, chercher ailleurs.

## Limites

- Le tampon tourne : 512 entrées maximum, sans horodatage matériel externe.
- Ce dump ne dit rien de l'image réelle : le contrôle visuel reste à l'opérateur.
- `regmap_read` est appelé hors du spinlock du ring, mais sous le spinlock du
  regmap MMIO ; le handler tracé reste en contexte process.
- Le paramètre doit rester `N` en production ; cette instrumentation n'est pas
  un correctif.
