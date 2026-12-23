# Intégration des patchs, lock Nix et CI

État : méthode issue des cycles K/F/E/K2/K2b du 2026-12-09. Objectif : éviter
les éditions de patchs fragiles, les CI noyau lancées sur une mauvaise révision
et les pertes de correctifs par sous-ensemble local.

## 1. Éditer un patch dans un vrai checkout

Ne pas éditer manuellement un fichier `.patch` : le contexte `-`/`+` et les
comptes de hunks dans `@@ ... @@` doivent être recalculés, ce qui a causé une
erreur lors du fix K2b (ligne de contexte transformée en ajout, compteur
corrigé deux fois).

Workflow :

1. Récupérer les sources exactes (FFmpeg 6.1.6 pour `ffmpeg-v4l2request`,
   version Kodi empaquetée pour les patchs Kodi).
2. Créer un checkout `git` temporaire et appliquer les patchs du paquet dans
  leur ordre (`0001…`, `0005…`, etc.).
3. Éditer les `.c`/`.h` normalement, compiler/tester, puis
  `git commit` et `git format-patch -1` (ou par série).
4. Remplacer le patch correspondant, lancer `git apply --check` sur un arbre
  vierge, puis `nix build .#ffmpeg-v4l2request` et `nix build .#kodi`.
5. Commit séparé pour le changement fonctionnel ; documentation dans un commit
  ultérieur. Pas d'`--amend` des évolutions déjà livrées.

`2ba0e71` devait simplement ajouter un garde
`if (!v4l2_request_capture_pixelformats[i].afbc) continue;` dans la boucle
AFBC de `0005`. Le fichier est un diff — le checkout évite d'avoir à recalculer
ce diff à la main.

## 2. Ordre : userspace d'abord, noyau ensuite seulement si nécessaire

L'AFBC H.265 était déjà exposé par la base Armbian ; le banc P010 n'était pas
un manque noyau. La chaîne a été :

1. E — adoption du socle complet PR #11321, CI `48319247654` ;
2. K2 `6474daf` — taille affichée/veto/S_FMT, CI `48324368001`, banc P010 ;
3. K2b `2ba0e71` — boucle limitée à `.afbc`, CI `48349544177`, banc AFBC 1:1.

Avant un nouveau cycle noyau, refaire le test CLI FFmpeg sur le banc. Il permet
de distinguer « le pilote n'énumère pas AS01 » (noyau), « le pilote garde P010
après S_FMT » (driver) et « le userspace choisit P010 » (FFmpeg). Une CI noyau
coûte 1 h 20-1 h 45 sur ARM natif ; ne pas la lancer sur une hypothèse userspace.

## 3. Synchronisation branche userspace → CI → cache → lock F

Avant de bump la branche F (`spike/h618-4k-all`) :

1. pousser la branche userspace `feat/h618-afbc-import` ;
2. déclencher le workflow Kodi :
   `gh workflow run build --repo zibaone/nix-v4l2-request --ref feat/h618-afbc-import` ;
3. attendre `gate-x86_64` **et** `build-aarch64` verts, puis vérifier
   `Publier les sorties au cache` dans le job ;
4. seulement ensuite mettre dans `flake.nix` la révision exacte, faire
   `nix flake lock --update-input v4l2request`, puis construire le toplevel
   avec `--option narinfo-cache-negative-ttl 0`.

La première CI F `48285103823` a échoué parce que le lock restait sur
`a98f191` (patch `Create` cassé) malgré K poussé. Le pin `1fc1e7b` a corrigé ce
point, puis les pins `6474daf` et `2ba0e71` ont suivi la même discipline. Le
toplevel K2b final est `rvy8ij1…`, branche F `47857cd`.

Ne pas utiliser `--override-input` pour une branche poussée/cache si le résultat
doit être reproduit par le lock : la révision doit apparaître dans
`flake.lock` et le commit Git.

## 4. Suivi de la base noyau E

La série vient de PR Armbian
[#11321](https://github.com/armbian/build/pull/11321), tête
`SomeComputerGuy/build`, branche `pr2/feat/sunxi-h616-vdec-spec`, commit
`d0add09` : 58 patches + 3 DI300 = 61. La PR est **ouverte, non mergée**.

Conserver dans le paquet noyau : URL, branche, rev, série exacte et résultats
d'application. Leçon E : la série locale partielle avait perdu l'AFBC H.265,
alors que la série Armbian 743 complète l'exposait déjà. Ne pas revenir à un
sous-ensemble sans analyse de dépendances.

Points liés à garder dans les checks : les deux hunks reset-VE dépendent de
`cedrus-wait-dst-fences` (appliqué avant), les patches AFBC/reconstruction
(`reconstruct-10-bit…`, `keep-the-references…`) se composent avec VSU/FBD, et
`top=4` est publié dans le rectangle compose.
Un rebasage upstream doit refaire les `git apply --check`, pas seulement le
build final.

## 5. Qualité et amont

Les corrections K2/K2b sont utiles au-delà du banc : coded size vs display,
profondeur AFBC, relecture de `S_FMT`. Une version propre peut être proposée à
l'amont `v4l2-request`, puis Kodi 0013/0007 discutés séparément. Avant cela :
tests de [tests-selection.md](tests-selection.md) et duplication du commentaire
de décision évitée au maximum.

Le VP9 (`set controls failed EINVAL`) a une racine précise dans
`v4l2_request_vp9_init` mais n'est pas un prérequis de la chaîne H.265 : le
traiter en lane/commit dédié, avec une mesure de playback réelle.

## 6. Critères avant de dire « intégration propre »

- [ ] tests purs de sélection AFBC verts dans `nix flake check` ;
- [ ] `git apply --check` de la série et `nix build` userspace vert ;
- [ ] CI Kodi gate x86+aarch64 verte et cache effectivement vérifié ;
- [ ] lock F == rev userspace CI, toplevel référencé ;
- [ ] banc : `Create`/`Map`/fb/CTL et contrôle visuel dans une lecture isolée ;
- [ ] bruit et offset localisés, non « corrigés » par essai de knobs ;
- [ ] docs de la série E et résultats mis à jour avec commit explicite ;
- [ ] VP9 laissé explicitement hors verdict si non corrigé.

## 7. Cas réel : P0 (2026-12-13)

P0 (`4c41c97`, CI `49158658693` verte) n'étant **pas temporaire**, la branche F
a été bumpée plutôt que déployée avec `--override-input` :
`spike/h618-4k-all` commit `5d21627`, lock `v4l2request` = `4c41c97…`, toplevel
`f7zzsn3m…`.

Vérification après reboot de `.28` :
- `Create format=0x30315559 modifier=0x800000000000061 linear10=false`,
  `findPlane=true`, `Map fourcc=0x30315559 … planes=1 modifier=0x800000000000061` ;
- lecture `4k50-main10-120s.mp4` : `speed=1`, `fb=format=RGB format=YU10`,
  `CTL=ff000015`, `commit_failed=0` ;
- lecture arrêtée proprement avec `Player.Stop`, `Player.GetActivePlayers` vide.

Le refactor P0 est donc sans changement de comportement observable sur le
chemin AFBC 1:1.

## 8. Cas réel : P3 (2026-12-14)

`0007` a d'abord été tenté sans contrôle de probe (`908bc1e`, CI annulée) :
le banc a confirmé le même EINVAL, car `ctx->bit_depth` restait à zéro quand
la file de capture devenait occupée. Version retenue `1e93c47` : descriptif
de sonde profile 2 / 10 bits / 4:2:0 / 64×64. CI `49183830487` verte,
bump F `005636a`, toplevel `zwy47mmx…` déployé sur `.28`.

Leçon méthodologique : la CI native aarch64 construit et pousse le cache en
~1 h 20 ; un build local équivalent sous qemu prenait > 1 h et doit être
interrompu dès que la CI couvre le même chemin.
