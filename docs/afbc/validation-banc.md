# Procédure de validation AFBC sur le banc H618

État : procédure suivie au 2026-12-09 sur `root@192.168.1.28`
(Orange Pi Zero 3, Kodi 21.3 GBM, noyau 7.3.6). Le kiosque de production
`.27` ne doit pas être touché.

## 1. Deux usages, deux niveaux de preuve

**Replay diagnostique** : faire défiler des clips pour regarder l'image et
voir rapidement le chemin choisi. Il peut mélanger plusieurs lectures dans le
même boot et sert au debug. Il ne soutient ni une mesure de performance ni une
affirmation « validé ».

**Mesure validée** : un clip, un boot froid et une fenêtre de logs isolée pour
ce clip. Le banc auto-lit le 4K50 Main10 au boot ; cette lecture constitue la
mesure du boot. Tout chiffre fps/drops/offset qui n'aurait pas été isolé ainsi
doit rester marqué « non mesuré ».

## 2. Préparer la lecture

- Kodi actif : `systemctl is-active kodi`.
- Logs : `/var/lib/kodi/.kodi/userdata/advancedsettings.xml` avec
  `<loglevel>1</loglevel>` pour voir les logs Kodi debug ; `AFBC requested`
  n'est jamais une preuve.
- Lecture : `/var/lib/kodi/play-report.sh <clip> [attente]` utilise
  `Player.Open` en JSON-RPC sur `127.0.0.1:9090`.
- Les clips courts peuvent finir avant `Player.GetProperties` : `speed=0`
  n'est donc pas une preuve d'échec. Vérifier aussi `Player.GetActivePlayers`.
- Ne pas figer l'ID du plan vidéo (35/41/45… changent au boot). Filtrer par
  `format=`/`fourcc`/`Map`, jamais par un numéro relevé une fois.

Pour une mesure à froid, noter l'heure de `Player.Open` et n'extraire que les
lignes de cette fenêtre. `grep ... | tail -1` peut renvoyer le `Map` du clip
précédent : c'est exactement ce qui est arrivé pour le VP9 lors du replay.

## 3. Preuves à collecter par chemin

### FFmpeg (CLI diagnostique)

Binaire patché dans le store (chemin à identifier sur le banc, ne pas le
figer dans un document) :

```sh
env -u V4L2_REQUEST_AFBC V4L2_REQUEST_AFBC_MODE=3840x2160 \
  <ffmpeg> -loglevel debug -hwaccel drm -hwaccel_output_format drm_prime \
  -i <clip> -frames:v 3 -f null - 2>&1 |
  grep -Ei 'AFBC|pixelformat|capture|driver'
```

Attendu AFBC : `selecting AFBC capture format AS01`, puis
`v4l2_request_init_context: pixelformat=AS01`.
Attendu repli : warning `driver enumerates no AFBC...` ou `driver kept P010...`.

Le 2026-12-09 avant K2b, la commande loguait :
`capture P010 ... AFBC requested` puis `selecting AFBC capture format P010`.
C'était la preuve directe du défaut de boucle, pas la preuve que le noyau
n'exposait pas AS01.

### Kodi (chemin réel)

Extraire, dans la fenêtre du clip :

```sh
grep -Ei 'AFBC 1:1|stream size matches|Create format|findPlane|Map fourcc' \
  /var/lib/kodi/.kodi/temp/kodi.log
grep -Ei 'commit_failed|ERANGE|WARN_ON|set controls failed' \
  /var/lib/kodi/.kodi/temp/kodi.log
grep -oE 'format=[A-Za-z0-9]+' /sys/kernel/debug/dri/0/state | sort -u
grep -E '^005000:' /sys/kernel/debug/regmap/1100000.planes-planes/registers
```

AFBC attendu :
- `Create format=0x30315559 modifier=0x800000000000061 size=3840x2160 linear10=false` ;
- `findPlane=true` ;
- `Map fourcc=0x30315559 3840x2160 planes=1 modifier=0x800000000000061` ;
- `format=YU10` dans le state et FBD `CTL=ff000015` observé en 1:1 ;
- `commit_failed=0`, sans `ERANGE`/`WARN_ON`.

Linéaire attendu : `P010 = 0x30313050` (10 bits hors 1:1),
`NV12 = 0x3231564e` (8 bits), 2 plans dans `Map`.

## 4. Résultats du replay 2026-12-09

Après F `47857cd` (toplevel `rvy8ij1…`), lecture de chaque type :

| Clip | Chemin observé |
|---|---|
| `720-h264-8.mp4` | NV12, 1280×720, 2 plans, modifier 0 |
| `1080-h264-8.mp4` | NV12, 1920×1080, 2 plans, modifier 0 |
| `1080-mandel10.mp4` | P010, 1920×1080, 2 plans, modifier 0 |
| `4k30-mandel10.mp4` | YU10 AFBC, 3840×2160, 1 plan, modifier AFBC |
| `4k50-8bit.mp4` | NV12, 3840×2160, 2 plans, modifier 0 |
| `vp9-4k10.webm` | `set controls failed EINVAL`, repli (lane séparée) |
| `4k50-main10.mkv` puis `4k50-main10-120s.mp4` | YU10 AFBC, `CTL=ff000015`, `commit_failed=0` |

`4k50-main10-120s.mp4` : `speed=1`, `pct≈9 %` au moment de la lecture. Ce sont
des mesures de chemin/format, pas une nouvelle mesure de fps. Les 62,2 img/s
AFBC et 21,7 img/s P010 viennent de mesures antérieures.

## 5. Contrôle visuel obligatoire

Les preuves ioctl/Kodi/DRM ne suffisent pas à juger l'image : bruit dans une
zone grise et éventuel décalage de 4 lignes restent à qualifier. Si un défaut
visuel est signalé, appliquer [bruit-et-offset.md](bruit-et-offset.md) avant
de modifier FBD/VSU.

## 6. Arrêt propre

`Player.Stop` exige `playerid` :

```sh
printf '%s' '{"jsonrpc":"2.0","id":1,"method":"Player.Stop","params":{"playerid":1}}' \
  | timeout 5 nc 127.0.0.1 9090
```

Vérifier `Player.GetActivePlayers` vide. Ne pas rebooter pour arrêter une
lecture : l'autoplay relancerait le 4K50 Main10.

## 7. P2 — débit de décodage 4K50 Main10 (2026-12-13)

Protocole CLI reproductible, **pas** une mesure de rendu Kodi : binaire K2b
`8034dwn7…`, clip `4k50-main10.mkv` (8 s, 400 images), 3 passes par mode,
`-hwaccel drm -hwaccel_output_format drm_prime -f null`, compteur d'IRQ
`1c0e000.video-codec` relevé avant/après chaque passe.

| mode | fourcc négocié | passes | fps FFmpeg | IRQ/passe |
|---|---|---|---|---|
| P010 linéaire | `P010`, `sizeimage=42118176` | 3 | 54 / 54 / 54 | +400 |
| AFBC | `AS01`, `sizeimage=17234976` | 3 | 77 / 77 / 77 | +400 |

Négociation vérifiée en `-loglevel debug` :
`AFBC off` pour P010 ; `selecting AFBC capture format AS01` pour AFBC.
400 IRQ pour 400 images dans les deux modes : le débit mesuré correspond bien
à 400 décodages réels. Les chiffres historiques (20,5 / 62,2 img/s) venaient
d'un autre empilement noyau/userspace ; ils ne doivent pas être mélangés avec
cette mesure.

Aucune mesure de fluidité Kodi n'est jointe à ce tableau : elle exigerait une
lecture isolée à froid et des compteurs de frames côté lecteur, pas un bench
CLI.

## 8. P3 — VP9 4K10, diagnostic et correctif (2026-12-14)

Symptôme : `v4l2_request_queue_decode: set controls failed …, Invalid argument
(22)` sur `vp9-4k10.webm`, y compris après l'adoption de la série E (noyau
PR #11321).

Diagnostic réalisé avec un binaire FFmpeg aarch64 jetable (`ygnn8ilv…`)
instrumenté pour retenter chaque contrôle séparément quand
`VIDIOC_S_EXT_CTRLS` échoue :

- `control[0] id=0xa40a2c` (`V4L2_CID_STATELESS_VP9_FRAME`) : **échec EINVAL** ;
- `control[1] id=0xa40a2d` (`V4L2_CID_STATELESS_VP9_COMPRESSED_HDR`) : succès.

Le contrôle de probe ajouté par `0003` décrivait une frame de référence
**8 bits** ; `cedrus_try_ctrl` latche alors `ctx->bit_depth = 8` et refuse la
première vraie frame 10 bits dès que la file de capture est occupée
(`ctx->bit_depth < dec->bit_depth`). Une première tentative sans aucun
contrôle au probe (`908bc1e`) a échoué de la même façon, confirmant que le
bit_depth doit être posé **avant** la première frame, pas laissé à zéro.

Correctif `1e93c47` (`0007-v4l2-request-vp9-probe-10bit.patch`) : sonde avec
un descriptif neutre profile 2 / 10 bits / 4:2:0 / 64×64 ; les contrôles par
frame restent ceux du flux réel.

Vérification CLI sur le banc avec le binaire local `4f2fksl…` :
`Using V4L2 media device /dev/media0 (cedrus) for VP9F`, 400 images décodées
sans erreur, aucun `set controls failed`. Négociation en P010
(`sizeimage=42118176`) car aucun `afbc_mode` n'est publié en CLI ; la voie
Kodi doit être reverifiée après déploiement du toplevel bumpé.

### Vérification Kodi après déploiement (2026-12-14 02:37–02:41)

Toplevel `zwy47mmx…` (commit F `005636a`, lock `1e93c47`, noyau E inchangé),
CI Kodi `49183830487` verte (gate-x86 + aarch64 natif). Le build local sous
qemu du même toplevel a été **arrêté** dès que la CI a été lancée : le cache
CI a ensuite suffi à le composer.

VP9 4K10 (`vp9-4k10.webm` concaténé 10× en diagnostic puis clip original
restauré) : `CDVDVideoCodecDRMPRIME::Open - using decoder Google VP9`,
`AFBC 1:1, stream size matches mode 3840x2160`, `speed=1`, `fb=format=RGB
format=YU10`, `CTL=ff000015`, `commit_failed=0`, zéro `set controls failed`.
Régression 4K50 Main10 (`4k50-main10-120s.mp4`) : `speed=1`, `fb=YU10`,
`CTL=ff000015`, zéro erreur de commit. Lecture arrêtée, aucun player actif,
Kodi actif.

## 9. P4a — fluidité Kodi et offset (2026-12-14)

### Offset de 4 lignes — non mesurable par capture Kodi

Une mire à repères aurait permis de mesurer le décalage, mais la capture
d'écran Kodi (`Input.ExecuteAction` action `screenshot`, après activation de
`debug.screenshotpath` dans `guisettings.xml`) ne contient que le plan
graphique : écran noir + spinner, jamais le plan vidéo DRMPRIME. La capture
fait 7680×4320 et n'affiche ni la mire ni le rectangle gris. La config a été
restaurée (`advancedsettings.xml` supprimé, `guisettings.xml` revenu à la
sauvegarde) et Kodi redémarré.

Ce qui reste vérifiable : le noyau E publie `top=4` dans le rectangle
`COMPOSE` (patch `report-the-H-265-AFBC-picture-offset...`), tandis que Kodi
logue `Map … crop=0+0`. Le décalage visuel reste donc **non mesuré**, pas un
défaut constaté.

### Fluidité — mesures Kodi à froid

Méthode : après reboot, un seul clip mesuré par boot, ouverture par JSON-RPC
direct, fenêtre stable de 10 s après 2 s de mise en route. Deux compteurs
indépendants : IRQ `1c0e000.video-codec` (un IRQ par image décodée, validé à
400 IRQ / 400 images en CLI) et lignes `CVideoLayerBridgeDRMPRIME::Map
fourcc=…` du log (une ligne par image présentée sur le plan DRM).

| clip | contenu | décodage (IRQ) | présentation DRM (Map) |
|---|---|---|---|
| `4k50-main10-120s.mp4` | 3840×2160 HEVC Main10 50 fps | **30,0 fps** | **15,0 fps** (`YU10` / AS01) |
| `1080-mandel8.mp4` | 1920×1080 HEVC 8 bits 30 fps | **30,0 fps** | plan GLES, pas de Map DRMPRIME |

Le chemin Kodi 4K50 Main10 AFBC **ne tient donc pas 50 fps** : le décodeur
tourne à 30 fps et le plan DRM à 15 fps, avec `speed=1` (le temps avance, les
images sont perdues). Le chiffre CLI de 77 img/s (§7) est un débit de
décodage pur, pas une fluidité de lecture. Le 1080p 8 bits, lui, est au fps
du contenu. Aucune erreur `commit_failed`/ERANGE dans ces mesures.

## 10. Cause du plafond de présentation à 15 fps (2026-12-14)

### Ce que ce n'est pas

- **Pas le commit DRM** : strace attaché à `kodi.bin` pendant 10 s de lecture
  4K50, `-e trace=ioctl -T` : 150 `DRM_IOCTL_MODE_ATOMIC` réels (chaque commit
  fait un `TEST_ONLY` puis le vrai), durée médiane **153 µs**, max 213 µs.
  Aucun commit ne dépasse 1 ms.
- **Pas le flag `KODI_GBM_DISABLE_ASYNC_FENCE`** : avec un service temporaire
  sans la variable (`m_eglFence` non nul → `DRM_MODE_ATOMIC_NONBLOCK`), la
  mesure reste 30 fps décodage / 15 fps présentation, avec en plus deux
  `CDRMAtomic::DrmAtomicCommit - atomic commit failed: Device or resource busy`.
  La variable sert à éviter ces `EBUSY`, pas à fixer le débit.

### Ce que c'est

Log debug niveau 1 pendant la même fenêtre de 10 s :
**150** `CVideoPlayerVideo::OutputPicture - timeout waiting for buffer` pour
**151** `Map fourcc=0x30315559`. Chaque timeout est suivi d'un `Map` **6 ms
plus tard** (médiane), et le cycle se répète toutes les ~67 ms.

Code Kodi 21.3 correspondant :

- `cores/VideoPlayer/VideoPlayerVideo.cpp:925-934` :
  `maxWaitTime = min(max(timeToDisplay + 500ms, 50ms), 500ms)` ;
  `WaitForBuffer(...)` échoue → log `timeout waiting for buffer` → `OUTPUT_AGAIN`.
- `VideoRenderers/RenderManager.cpp:1069-1110` : `WaitForBuffer` attend par
  tranches de 50 ms tant que `m_free` est vide.
- `RendererDRMPRIME.cpp:177-183` : `NeedBuffer()` renvoie vrai pour
  `m_iLastRenderBuffer` : le buffer affiché reste épinglé ; `NUM_BUFFERS = 6`.

Donc, dès que le pool de rendu n'a pas de slot libre au moment où le thread de
sortie le demande, celui-ci consomme un timeout de **50 ms** avant de réessayer.
Avec ~17 ms de travail annexe, le cycle fait ~67 ms : **15 images/s**, soit
exactement le plafond observé. Le décodage suit à 30 fps, la présentation à
15 fps ; le CLI à 77 img/s porte uniquement sur le décodeur.

### Correctifs possibles (non appliqués)

1. Ne pas plancher `maxWaitTime` à 50 ms dans `OutputPicture` (ou attendre
   l'événement de présentation au lieu de timeout) : la sortie ne paie plus
   50 ms par image quand le pool se libère juste après.
2. Agrandir/ajuster le pool `CRendererDRMPRIME` et la politique `NeedBuffer`
   pour qu'un slot soit disponible quand `OutputPicture` le demande.

À valider par patch userspace + CI + mesure isolée avant toute conclusion de
fluidité 50 fps.

## 11. Correctif 0015 et activation Yatse (2026-12-14)

### Correctif

`fe874f0` (`0015-drmprime-ne-pas-epingle-le-buffer.patch`) : `CRendererDRMPRIME::NeedBuffer()`
renvoie désormais `false`. Le patch `0011` attend toujours la fence de flip
dans `VideoLayerBridgeDRMPRIME::Acquire()` avant de restituer le tampon, donc
la durée de vie reste sûre ; le renderer ne prive plus le pool de 6 d'un slot.

CI Kodi `49244932378` verte (gate x86 + aarch64 natif). Bump F `0f17d9b`,
toplevel final `f6phx8pymb5bcj9m43sz0qs4lrlck060…` déployé sur `.28`.

Mesure après reboot, 10 s de `4k50-main10-120s.mp4`, strace attaché au seul
thread principal de `kodi.bin` (pour ne pas perturber tous les threads) :

- `OutputPicture - timeout waiting for buffer` : **0 pendant la lecture**
  (2 au total dans le journal, tous deux au `Player.Stop`) ;
- commits `DRM_IOCTL_MODE_ATOMIC` : **29,5 / s** (avant : 15 / s) ;
- IRQ `video-codec` : **34,8 / s** (avant : 30 / s) ;
- `speed=1`, aucun `commit failed`, `EBUSY` ou `flip fence not signalled`.

Le plafond de 50 ms n'est plus le facteur limitant. Le reste est borné par le
décodeur (~35 img/s dans Kodi contre 77 img/s en CLI nu) ; ne pas en conclure
une lecture 50 fps complète.

### Yatse

Le banc n'était pas découvrable : `services.avahi.enable` était absent, le nom
annoncé restait `Kodi`, le port 9090 n'était pas ouvert, et ce Kodi n'est pas
compilé avec `HAS_ZEROCONF` (aucune bibliothèque avahi dans la closure). Le
module `bench-kodi.nix` ajoute maintenant :

- `avahi-daemon`, `publish.enable` et `publish.userServices` ;
- firewall TCP 8080 + 9090, UDP 5353 + 9777 ;
- `services.devicename = zero3-banc` ;
- deux unités `avahi-publish-service` qui annoncent `_xbmc-jsonrpc._tcp` (9090)
  et `_xbmc-jsonrpc-h._tcp` (8080) avec l'UUID lu dans `guisettings.xml`.

Vérifié après reboot : `avahi-browse -rt _xbmc-jsonrpc._tcp` donne
`zero3-banc jsonrpc-tcp`, `nixelec-zero3.local`, `192.168.1.28:9090` ;
`_xbmc-jsonrpc-h._tcp` donne le port 8080 ; `curl -u kodi:bench` sur
`http://192.168.1.28:8080/jsonrpc` répond `pong`. Les quatre unités
(avahi, deux publish, kodi) sont actives.

## 12. Residual après 0015 — où chercher 50 fps (2026-12-14)

Strace attaché au seul thread principal, 10 s de 4K50 après le correctif :

| appel | /s | médiane |
|---|---|---|
| `DRM_IOCTL_MODE_ATOMIC` | 29,9 | 0,25 ms (max 60,8 ms une fois) |
| `DRM_IOCTL_PRIME_FD_TO_HANDLE` | 14,9 | 2,26 ms |
| `DRM_IOCTL_MODE_ADDFB2` | 14,9 | 0,065 ms |
| `DRM_IOCTL_MODE_RMFB` | 14,9 | 0,047 ms |
| `DRM_IOCTL_GEM_CLOSE` | 14,9 | 2,64 ms |
| `ppoll` (fence de flip) | 16,7 | 0,047 ms |

Le commit n'est toujours pas le goulet, et l'attente de fence de `0011` est
rapide. Le résidu se situe entre 30 et 35 img/s dans Kodi, alors que le CLI nu
décodant sans export DRM tient 77 img/s. Pistes classées pour la suite :

1. augmenter le nombre de buffers en vol (pool `CRenderManager` à 6) pour
   laisser le décodeurprendre de l'avance sur la présentation ;
2. ne pas recréer un FB DRM par image : mettre en cache `fb_id` par dma-buf
   (~15 additions/suppressions par seconde, ~5 ms/s cumulés) ;
3. ne réveiller l'attente de flip que quand le buffer exact est réutilisé
   (restitution N+1), sans modifier la sécurité apportée par `0011` ;
4. vérifier que Kodi ne décide pas lui-même de cadencer à 30 fps
   (`fpsdetect`, horloge, stats codec) avant d'accuser le pipeline DRM.

Aucune de ces pistes ne justifie un cycle noyau : le VPU et le commit sont
mesurés capables de dépasser 50 img/s.

## 13. Correction : le zero3 est bien en HDMI 2.0

Le banc annonce dans `dmesg` : `sun8i-dw-hdmi 6000000.hdmi: Detected HDMI TX
controller v2.12a with HDCP (DWC HDMI 2.0 TX PHY)`, Compatible DT
`allwinner,sun50i-h616-dw-hdmi`. L'affirmation « HDMI 1.4 » était fausse pour
le zero3 (elle vaut éventuellement pour un h96).

En revanche le **sink branché sur le banc** n'expose dans son EDID que
`3840x2160@30` comme mode préféré, puis 29,97/25/24 Hz ; aucun 4K50/60.
`modetest` confirme le CRTC 49 en `3840x2160`, mode #0 30 Hz. C'est cette
fréquence de rafraîchissement qui borne la présentation à ~30 images/s,
pas le VPU ni le commit DRM. Attendre 50 ou 60 img/s sur ce banc exige un
sink dont l'EDID annonce ces modes (ou un EDID forcé côté hôte), pas un
correctif logiciel supplémentaire.

## 14. Étapes 1 et 2 — résultat (2026-12-14)

**1. Cadence imposée par Kodi : écartée.** `JSONRPC.Introspect` ne montre
aucune propriété de flux utilisable, `fpsdetect` n'est pas réglé (donc 0 =
confiance dans le codec) et le log du lecteur annonce bien un flux 50 fps.
La limite à 30 images/s vient du **mode HDMI négocié** (§13), pas d'une
décision de cadence dans Kodi.

**2. Pool de rendu 12 buffers (`52e3888`, CI `49264042950` verte).** Bump F
`4152064`, toplevel `6yvccjn7z61yflaq2d877rsmzhs2gd19…` déployé sur `.28`.
Mesure après reboot, 10 s de `4k50-main10-120s.mp4`, strace sur le seul thread
principal :

| mesure | avant (6 buffers) | après (12 buffers) |
|---|---|---|
| commits DRM | 29,5 /s | 29,5 /s |
| décodage IRQ | 34,8 /s | **38,9 /s** |
| `timeout waiting for buffer` | 0 | 0 |

Le pool plus profond donne ~4 img/s de marge au décodage, mais la
présentation reste exactement à 29,5 /s : elle est plafonnée par le rafraî-
chissement 30 Hz du sink. Aucun gain de fps visible n'est attendu sur ce banc
tant que l'EDID n'annonce pas 50/60 Hz ; le correctif reste utile pour un sink
4K50, où il évite de re-starver le décodeur.

## 15. EDID du sink — lecture brute

EDID 256 octets, version 1.3, 1 extension CTA-861 rev 3, analysé depuis
`/sys/class/drm/card0-HDMI-A-1/edid` :

- VIC annoncés : 3, 4, 5, 7, 16, 18, 19, 20, 22, 31, 32, 33, 34, **93, 94,
  95, 98, 99, 100**. Ce sont les modes 4K 24/25/30 Hz et 4096 24/25/30 ;
- **aucun VIC 96 (3840×2160@50) ni 97 (@60)** ;
- HDMI VSDB `030c003000b84420008001020304`, OUI 0x0c03, `max_tmds_MHz = 640`
  → le sink annonce une liaison HDMI 2.0 (18 Gbit/s) au niveau électrique.

Donc l'EDID est lisible et cohérent (pas une corruption de DDC) : c'est la
liste de modes du sink qui omet 4K50/60, pas une limite de bande passante
annoncée. Un câble inadapté peut empêcher une liaison 18 Gbit/s de se faire,
mais il ne retire pas des VIC d'un EDID correct. Pistes à tester sur le poste :
autre port HDMI du téléviseur, câble Premium High Speed, réglage HDMI 2.0 /
mode PC du port. Un EDID forcé côté hôte reste possible (`drm.edid_firmware`)
mais peut rendre l'écran noir : à ne tenter qu'avec un moyen de retour.

## 16. Rectangles roses — conclusion (2026-12-14)

L'utilisateur a signalé des rectangles roses en bas à droite, changeant en
cours de lecture. L'A/B avant/après `0015` donne la même image : le correctif
de pool n'est pas en cause.

Capture à 1 image/s possible uniquement sur le chemin 8 bits NV12
(`4k8bit.mkv`) avec `ffmpeg -f kmsgrab -device /dev/dri/card0 -framerate 1
-vf "hwdownload,format=nv12,scale=960:540"`. 12 PNG dans
`~/.../scratch/kms-frames/kms-01.png … kms-12.png`. Sur le chemin AFBC YU10,
`kmsgrab` échoue (`Framebuffer pixel format 30315559 is not a known supported
format`) et le screenshot Kodi ne prend que le plan graphique : aucune capture
directe du plan vidéo AFBC n'est disponible.

Comparaison avec le décodage logiciel de `4k8bit.mkv` (`src8-1.png`,
`src8-4.png`) : le rectangle quadrillé rose/magenta en bas à droite, à cheval
sur les bandes bleue, magenta et cyan, est **déjà encodé dans la source**, à
position fixe. Ce qui change en cours de lecture, c'est la fine ligne
diagonale animée par la mire (présente dans la source à `t=1 s` et `t=4 s`).
Verdict : motif de test, pas artefact AFBC ni course de buffer. Aucun correctif
noyau/userspace supplémentaire n'est justifié par cette observation.

## 17. Upscale 1080p → 4K (2026-12-14)

Trois clips 1920×1080 lus avec le CRTC à 3840×2160, fenêtre stable de 10 s,
repeat=one, toplevel `6yvccjn…` :

| clip | contenu | format plan DRM | IRQ mesuré | anomalies |
|---|---|---|---|---|
| `1080-mandel10.mp4` | HEVC Main10 30 fps | `P010`, 2 plans, modifier=0 | 29,7 /s | aucune |
| `1080-mandel8.mp4` | HEVC 8 bits 30 fps | `NV12`, 2 plans, modifier=0 | 29,6 /s | aucune |
| `1080p10bit.mkv` | HEVC Main10 25 fps | `P010`, 2 plans, modifier=0 | 24,4 /s | aucune |

`speed=1`, zéro `ERANGE`, `commit failed`, `set controls failed`,
`flip fence not signalled`. Un seul `OutputPicture - timeout waiting for
buffer` par clip, toujours au `Player.Stop`, pas pendant la lecture.

Comme prévu par la règle 1:1 de `0013`, l'AFBC n'est jamais choisi en upscale :
le flux 1080p n'a pas la taille du mode CRTC, donc FFmpeg reste sur le chemin
linéaire P010/NV12 et le registre FBD reste à `CTL=00000000`. Le banc affiche
`1080-mandel10.mp4` en boucle pour contrôle visuel. Le downscale 4K → 1080p
reste à tester : il exige de passer le CRTC en 1080p60.

## 18. Downscale 4K → 1080p (2026-12-14)

Mode CRTC changé temporairement en 1920×1080@60 via
`videoscreen.resolution=28` / `videoscreen.screenmode=0192001080060.00000pstd`,
`videoplayer.adjustrefreshrate=0` (le lecteur ne repermutable pas en 4K).

| clip | circuit | format plan DRM | décodage | anomalies |
|---|---|---|---|---|
| `4k8bit.mkv` (H.264 8 bits 25 fps) | plan DRM natif | `NV12` 3840×2160, 2 plans, modifier=0 | 25,3 /s | aucune |
| `4k50-main10-120s.mp4` (HEVC Main10 50 fps) | repli GLES (garde `0010`) | `XR24` GUI seulement, P010 côté codec | 44,8 /s | aucune |

Zéro `ERANGE`, `commit failed`, `set controls failed` et
`flip fence not signalled`. Le registre FBD reste à `CTL=00000000` : le
downscale est fait par le scaler de plan DRM (8 bits) ou par GLES (10 bits),
pas par FBD/VSU. Le repli GLES du 10 bits est volontaire : `0010` refuse le
P010 linéaire au-delà de 2560 px de large à cause du scaler VI instable.
Aucune preuve ici pour activer FBD/VSU.

Le banc affiche `4k8bit.mkv` en boucle en 1080p60 pour contrôle visuel.

## 19. Préparation flotte (2026-12-14)

« Soak » = laisser le banc tourner en continu (>= 24 h) avec lecture en boucle,
puis vérifier au réveil `speed`, timeouts, `ERANGE`/`commit_failed`, compteurs
d'interruptions et état des services : les fenêtres de 10–20 s ne révèlent ni
fuite de buffers, ni dérive thermique, ni désynchronisation après beaucoup de
boucles. Ce test n'a pas encore été fait.

Le mode vidéo automatique est restauré sur le banc :
`videoscreen.resolution=16` / `screenmode=DESKTOP`, CRTC négocié
3840×2160@30 (`preferred` EDID), `videoplayer.adjustrefreshrate=0`.
Le mode 1080p60 forcé pour le downscale a été retiré.

`HavenOS` reste sale dans son arbre principal (54 commits locaux devant
`origin/main`, plus deux docs et `secrets/xtream-credentials.age` modifiés et
un spec non suivi). Aucun de ces fichiers n'a été touché. Une branche propre
`wip/h618-afbc-fleet-2026-12-14` a été créée depuis `HEAD` dans
`~/src/worktrees/h618-4k-20261129/havenos-fleet` ; `just gate` y est vert
(10/10 toplevels, 11/11 firewalls). Aucun bump ni déploiement de flotte.

## 20. Soak multi-unités et santé Loomhaven (2026-12-14)

Soak démarré sur `.28` : unité systemd `h618-soak`, échantillon toutes les 60 s
dans `/var/lib/kodi/soak.log` (Kodi, player, `speed`, `fb`, `CTL`, IRQ, RSS,
timeouts cumulés, erreurs DRM). Premier échantillon : `speed=1`, `fb=YU10`,
`CTL=ff000015`, `errors=0`. Arrêt : `systemctl stop h618-soak`.

Cibles supplémentaires joignables ce jour :
- `.23` `h96-max-h618-edge-kodi-2` : up, noyau 7.3.6, Kodi 21.3, cedrus
  enregistré, mais Kodi inactif et toplevel **différent** du candidat `.28` ;
  le soak n'y testera le patchset AFBC qu'après un déploiement canari.
- `.55` `transpeed-8k618-t-edge-kodi` : up, noyau **7.0.14**, Kodi 21.3,
  cedrus enregistré, écran différent. Utile comme témoin d'un autre
  affichage, pas comme preuve de la pile 7.3.6.

Décision d'architecture : orchestration et health gate basés sur Loomhaven
(identité de nœud, état maillage, événements) plutôt qu'un protocole parallèle.
`havenos switch` reste une spec (`docs/specs/havenos-deploy.md`), pas une
commande ; `havenos deploy` reste par hôte.

## 21. A/B flashs rouges — mesure indirecte (2026-12-14)

L'utilisateur a signalé des flashs rouges plein écran sur `4k50-main10-120s.mp4`
pendant le soak, puis n'a plus eu l'écran sous les yeux. Décodage logiciel de
36 images (1 img/s, premières 36 s) : aucun flash rouge hors de la bande rouge
fixe ; le tramage du rectangle gris est bien dans la source.

Basculement sur l'ancien toplevel `zwy47mmx…` (avant `0015`/`0016`) pour A/B :
même clip, même AFBC, `speed=1`, `fb=YU10`, `CTL=ff000015`, mais
**661 `timeout waiting for buffer` en ~20 s** et zéro erreur DRM. Retour au
toplevel candidat `6yvccjn…` : **1 timeout** (au démarrage), `errors=0`. Le
vieux toplevel est donc objectivement moins bon, indépendamment des flashs.

Aucune capture du plan AFBC n'étant possible sans écran/caméra externe, le
verdict visuel sur les flashs reste à l'utilisateur quand il revient devant
la TV. Le banc est laissé sur le candidat, clip en boucle, soak actif.

## 22. Alignement du zero3 sur les addons de flotte (en cours, 2026-12-14)

Le banc `.28` était encore sur `bench-kodi.nix` : 11 addons par défaut, aucun
`plugin.video.*`, `/run/havenos` vide, seulement `bench-kodi-settings.service`.
Décision de l'utilisateur : déployer les mêmes addons/configs que les autres
kiosques avec le compte Xtream partagé, sachant qu'il ne sera pas utilisé en
même temps qu'une autre box.

Branche propre `wip/h618-afbc-fleet-2026-12-14` dans HavenOS :
- pins candidats : nixbian `1f3dcbd`, nixelec `36f45db` (série PR #11321),
  v4l2request `52e3888` ; `nixelec.inputs.v4l2request.follows = v4l2request`
  restauré pour parité de cache ;
- clé hôte du banc ajoutée à `kodi_recipients` et secrets re-chiffrés
  (`10cfc94`), puis bump des pins (`2c073bb`) ;
- déchiffrement vérifié : `kodi-webserver-password` et `xtream-credentials`
  donnent le même SHA256 via la clé admin et via la clé hôte du banc ;
- `just gate` vert, toplevel évalué
  `xv3hq8z0c19n5c7s2rbqqj5hlz9rlcpz-…`.

Provision `--dry-run` refuse tant que l'image antérieure à M2 est en place :
le deploiement du toplevel est préalable. Le build local est lancé (les
dérivations noyau/Kodi ne sont pas toutes au cache) ; aucun deploy effectué
à ce stade.

### 22.1 Échec de build puis correctif

Le premier build a échoué sur le noyau : `nixelec` appliquait son
`0001-net-phy-add-ac300-ephy.patch` alors que nixbian `spike/h618-7.3-4k`
contient déjà `drv-net-phy-ac300-phy-add.patch` (`ac300-phy.c` existe déjà,
Makefile inversé). Le profil `spike` de nixelec applique
`boardPatches ++ spikePatches` (série média h616-vdec) sans les patches
vendor 7.0 dupliqués : `parts/hosts.nix` force donc
`kernel-sunxi64-spike` pour `orangepizero3-edge-kodi`, avec `cma=512M`
(comme le banc). Commit `216a339`. La dérivation ne contient plus qu'un
`drv-net-phy-ac300-phy-add.patch` et le DTS AC300 ; rebuild lancé.

## 23. Alignement zero3 terminé (2026-12-14)

Redémarrage effectué après accord. `.28` tourne
`ljl3c0jb…`, noyau `b8dmfwy…` (le même que précédemment, profil
`media-afbc`, donc AFBC conservé), `uname -r=7.3.6`, `systemctl --failed=0`.
`havenos-secrets`, `kodi-settings`, `kodi-addons` et `kodi-gbm` sont actifs.

`havenos provision --host root@192.168.1.28 --age-identity
~/.config/age/keys.txt --restart-kodi no` a poussé `xtream-credentials`
(compte partagé, accordé) et confirmé les trois secrets dans `/run/havenos`
avec les SHA256 attendus. Kodi JSON-RPC `Addons.GetAddons` : 52 addons,
dont `plugin.video.xtream`, `orange.tv`, `pluto.tv`, `rakuten.tv`,
`samsung.tvplus`, `sendtokodi`, `vstream`, `pvr.iptvsimple`,
`inputstream.*`, `script.module.tv_common` et `service.iptv.manager`. Les
répertoires `addon_data` correspondants existent, y compris
`plugin.video.xtream/settings.xml`.

Les anciennes mires du banc étaient dans l'ancien chemin non-persist, masqué
par le bind `/persist/var/lib/kodi` de la config de flotte. À régénérer si
une nouvelle mesure vidéo est nécessaire.

## 24. Écran sans signal après alignement — cause et correctif

La config de flotte a hérité de `video=HDMI-A-1:1920x1080@60` (noyau de
famille) et de `videoscreen.limitguisize=2` : Kodi annonçait
`GUI format 1920x1080, Display 3840x2160 @ 30` mais l'atomic commit échouait
en `ERANGE`, l'écran restait sans signal. Correctif immédiat à chaud :
`videoscreen.resolution=17` (`3840x2160@30`), `screenmode=0384002160030.00000pstd`
et `videoscreen.limitguisize=0`, puis redémarrage de `kodi-gbm`. Le CRTC est
revenu à `3840x2160@30`, `ERANGE=0`.

Permanent dans `parts/hosts.nix` (`482228d`) : `boot.kernelParams` ajoute en
`mkAfter` `cma=512M` et `video=HDMI-A-1:3840x2160@30` (le dernier `video=`
gagne), et `nixelec.kiosk.settings."videoscreen.limitguisize" = mkForce 0`.
Toplevel `gq7zv255…` copié et posé comme génération de boot ; le boot
en cours reste valide, un prochain redémarrage suffira pour pérenniser.
Vérifié après : 52 addons, 3 secrets, aucun `ERANGE`.

### 24.1 Mode auto appliqué

 Nouveau redémarrage avec la génération `1h46v8c6…` : `/proc/cmdline` ne
contient plus aucun `video=`, `cma=512M` est le dernier CMA, Kodi logue
`Checking resolution 16` puis `GUI format 3840x2160, Display 3840x2160 @ 30`.
CRTC `3840x2160@30`, `fb=71`, zéro `ERANGE`, zéro unité en échec, 52 addons
et les trois secrets présents. Le mode est désormais négocié depuis l'EDID,
sans paramètre vidéo forcé. Commit `9430c50`.

## 25. Géométrie AFBC visible — correctif général en préparation

Un flux VOD 4K affiché en `3840x1606` dans un tampon AFBC `3840x2160`
donnait `Map fourcc=0x30315559 3840x2160 crop=0+0` : les lignes de padding
non initialisées apparaissaient en rose. Forcer
`V4L2_REQUEST_AFBC=0` faisait disparaître le rose mais basculait sur le P010
linéaire à 3840 px, où le scaler VI du H618 produit des lignes horizontales
(raison de la garde `0010`). Ce n'est donc pas une solution.

Correctif userspace général dans `nix-v4l2-request`, branche
`feat/h618-afbc-geometry`, rev corrigée `9194e6e` (CI native `49532322908`
en cours au moment de l'écriture) :

- FFmpeg `0008` : la géométrie AFBC est calculée à part, l'AVFrame garde la
 taille visible `avctx->width/height` et publie `crop_right/crop_bottom`
 quand le fourcc AFBC est réellement négocié ;
- FFmpeg `0009` : le `VIDIOC_S_FMT` AFBC reçoit la taille du mode (pas la
 hauteur codée du flux). Mesuré sur le banc avec `00dec66` : un flux
 `3840x1606` donnait un tampon AFBC `3840x1604`, non multiple de 16, et des
 stries horizontales. Le pilote reclippe toutefois ce S_FMT, d'où `0010` ;
- FFmpeg `0010` : lire `V4L2_SEL_TGT_COMPOSE` / `COMPOSE_BOUNDS` que le noyau
 publie déjà pour l'AFBC H.265 (`top=4`, surface = image + 4) et en déduire
 `crop_top`/`crop_bottom`, au lieu de supposer un crop nul ;
- Kodi `0007` : `VideoBufferDRMPRIME` consomme les quatre marges ;
 `drmModeAddFB2WithModifiers` reçoit `visible + marges`, `SRC_X/SRC_Y`
 viennent du crop haut/gauche et `SRC_W/SRC_H` de la taille visible ;
- Kodi `0013` : `afbc_mode` est publié dès que la largeur du flux égale celle
 du CRTC et que sa hauteur est inférieure ou égale, au lieu d'exiger un 1:1
 strict. Toute autre largeur reste sur le chemin linéaire/GLES.

Vérifié localement en x86_64 : 16/16 cas du test pur `afbc-selection`
(dont `3840x1606` dans `3840x2160` → `crop_bottom=554`, codé `3840x2176` →
`crop_bottom=16`,padding largeur → `crop_right=20`), `kodi` et `ffmpeg`
construits, `hwconfig`/`afbc-fourcc`/`formatting` verts.

Premier déploiement à chaud sur le banc avec `7508fde` : le log `AFBC mode
fits stream {}x{} (mode {}x{})` n'avait que deux arguments, ce qui levait
`Thread Terminating with Exception: argument not found` et coupait la
lecture. Le banc a été remis sur la génération précédente `1h46v8c…` sans
reboot. Correctif `00dec66` : cinq arguments (`function`, largeur/hauteur du
flux, largeur/hauteur du mode), build x86, `gate` 11/11 verts, CI native
`49495014913` verte et déploiement à chaud `hm3f2vsj…`. Lecture relancée
sans exception, mais un flux `3840x1606` montrait encore des stries :
`Create ... size=3840x1604`, crop nul, parce que le S_FMT AFBC suivait la
hauteur codée au lieu du mode. Correctif `d5c05f4` (`0009`) : S_FMT aligné
sur `3840x2160`, crop_bottom attendu `556`, build x86 et `gate` 11/11 verts,
CI native `49513137938` verte, déploiement à chaud `83cp9m1l…`, mais le log
restait `Map fourcc=0x30315559 3840x1604 crop=0+0+0+0` : le pilote reclippe
le S_FMT. Correctif `9194e6e` (`0010`) : crop depuis le rectangle `COMPOSE`
du noyau, build x86 et `gate` 11/11 verts, CI native `49532322908` en cours.
Le banc est au menu, sans lecture ; aucune validation matérielle du résultat
visuel encore.
