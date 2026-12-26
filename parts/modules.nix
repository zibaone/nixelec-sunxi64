{ inputs, ... }:

let
  # Modèle B (2026-11-16) : la couche famille construit elle-même le noyau
  # sunxi64. nixbian ne fournit plus que l'export Armbian vanilla (sources,
  # série de patches, configuration) ; les patches vendor/board vivent ici.
  #
  # Un seul noyau pour toutes les cartes H616/H618 de la couche : il porte
  # l'union des patches et de la configuration mesurés sur la Zero3, la
  # Transpeed et la H96. Les différences entre cartes tiennent dans les données
  # de carte (DTB, modules, services), pas dans quatre noyaux distincts.
  familyKernel =
    # `extraConfig` : fragment ajouté APRÈS la configuration mesurée de la
    # famille. Sert aux noyaux dérivés qui ont besoin d'options en plus sans
    # toucher au noyau des kiosques (ex. noyau de transport : CONFIG_KEXEC).
    {
      pkgs,
      extraConfig ? "",
      # `profile` : "measured" = noyau de famille, série Armbian + patches
      # vendor/board de cette couche. "spike" = noyau de banc pour un saut de
      # version (7.3) : série Armbian seule, aucun patch vendor, un seul DTB.
      # "media" = noyau visé par le kiosque 4K : même base que `spike`, plus
      # les patches vendor qui s'appliquent encore sur 7.3 et la série média.
      # Les trois profils lisent le même `platforms.nix` nixbian ; seul
      # l'apport local change.
      profile ? "measured",
      # Cibles board autres que la Zero 3. Le profil `spike` ne produit que
      # le DTB de la Zero 3 : une box (Transpeed, H96) a besoin du sien, et
      # le H96 du patch board qui le crée — sans quoi l'image se construit
      # sans DTB et le système échoue au moment de l'installer.
      boardPatches ? [ ],
      boardDtbs ? [ ],
      # AFBC a l'affichage (bloc FBD des canaux VI). **Experimente et non
      # valide** au 2026-12-02 : le portage s'applique et les trois bugs
      # connus sont corriges, mais le buffer n'arrive pas a l'ecran (Kodi le
      # rejette a l'import EGL, et le flip GUI expire). Desactive par defaut
      # pour que `kernel-sunxi64-media` reste l'etat valide, celui qui scanne
      # NV12 et P010 par le plan VI. Voir backlog #70.
      afbc ? false,
      ...
    }:
    let
      # Compatibilité NixOS 26.11 (branche spike uniquement) : `linux-kernel`
      # a été retiré de `stdenv.hostPlatform`, mais `metadata/nix/library.nix`
      # de nixbian (pin inchangé) le lit encore. On ne rétablit `target` que
      # pour cet appel, avec le même calcul que 26.11, sans toucher aux pins.
      kernelPkgs =
        if pkgs.stdenv.hostPlatform ? linux-kernel then
          pkgs
        else
          pkgs
          // {
            stdenv = pkgs.stdenv // {
              hostPlatform = pkgs.stdenv.hostPlatform // {
                linux-kernel.target =
                  if pkgs.stdenv.hostPlatform.isx86 then
                    "bzImage"
                  else if pkgs.stdenv.hostPlatform.isAarch32 then
                    "zImage"
                  else if pkgs.stdenv.hostPlatform.isAarch64 || pkgs.stdenv.hostPlatform.isRiscV then
                    "Image"
                  else if pkgs.stdenv.hostPlatform.isLoongArch64 then
                    "vmlinuz.efi"
                  else
                    "vmlinux";
              };
            };
          };
      lib = pkgs.lib;
      spike = profile == "spike";
      media = profile == "media";
      helpers = import (inputs.nixbian.outPath + "/metadata/nix/library.nix") { pkgs = kernelPkgs; };
      platforms = import (inputs.nixbian.outPath + "/metadata/nix/families/sunxi64/platforms.nix");
      base = platforms."sunxi64-edge";
      system = pkgs.stdenv.hostPlatform.system;
      kernelSrc = inputs.nixbian.legacyPackages.${system}.sunxi64.kernelSrcs."sunxi64-edge";
      # Le `platforms.nix` de nixbian généré avant la bascule B peut encore
      # lister les quatre répertoires vendor. Ils vivent maintenant dans
      # `patches/kernel` de cette couche : on les retire de la liste nixbian
      # avant d'ajouter les patches locaux. L'export nixbian est régénéré
      # séparément (le filtre reste alors sans effet).
      baseKernelPatches = builtins.filter (p: builtins.match ".*/sunxi-7\\.0-[^/]+/[^/]+$" p == null) (
        base.kernel.patches or [ ]
      );
      meta = base // {
        linux_family = "sunxi64";
        family = "sunxi64";
        kernel = base.kernel // {
          src = kernelSrc;
          patches = baseKernelPatches;
        };
      };

      patchDir = ../patches/kernel;
      # Patches adaptes a 7.3.6, hors de `patches/kernel` pour ne pas changer
      # le store path du repertoire de patches sous 26.05 (parite drvPath).
      patch2611Dir = ../patches/26.11;

      # Série média H616/H618 adoptée de la PR armbian/build#11321
      # (SomeComputerGuy/build, branche pr2/feat/sunxi-h616-vdec-spec,
      # commit d0add09) : 58 patches `h616-vdec/` dans l'ordre exact du
      # series.conf de la PR (VP9, P010 10 bits, AFBC H.265/VP9, VC-1,
      # MPEG-4, 6K, correctifs cedrus), puis les patches DI300 de cette
      # couche. Base 7.3.6 + série Armbian 743 patches. Vérifié : 61 patchs
      # en `patch -p1 --fuzz=0` sur la base exacte, 0 rejet ; les deux patchs
      # reset-VE ont été régénérés contre l'état réel après
      # `cedrus-wait-dst-fences.patch` (plus aucun fuzz).
      mediaPatches = map (rel: "${patchDir}/media-7.3/${rel}") (
        builtins.filter (l: l != "") (
          lib.splitString "\n" (builtins.readFile "${patchDir}/media-7.3/series")
        )
      );

      # Patches venus de l'ancien export nixbian : ils ne sont pas Armbian.
      # L'ordre compte : l'AIC8800 patch suit le backport 3401 de la série
      # Armbian, et les DTS H96/Transpeed arrivent après les patches Ethernet.
      vendorPatches =
        lib.concatMap
          (
            dir:
            map (name: "${patchDir}/${dir}/${name}") (
              builtins.filter (name: builtins.match ".*\\.patch" name != null) (
                builtins.attrNames (builtins.readDir "${patchDir}/${dir}")
              )
            )
          )
          [
            "sunxi-7.0-hdmi-audio"
            "sunxi-7.0-cec"
            "sunxi-7.0-h96-max"
            # Apres h96-max : son 0001 modifie la dtsi H96 que ce dernier cree.
            "sunxi-7.0-board-audio"
            "sunxi-7.0-aic8800-kbuild"
            # Veille : watchdog et reveil IR, independants des series
            # precedentes ; en dernier pour ne pas decaler leurs hunks.
            "sunxi-7.0-veille"
          ];

      # Ordre mesuré : DTS Transpeed (0002 puis 0004), VP9 avant les fences
      # cedrus, CEC après. Un chemin de source en store porte son nom, donc ne
      # pas renommer ces fichiers sans accepter un nouveau hash de noyau.
      localPatches = map (name: "${patchDir}/${name}") [
        "0001-net-phy-add-ac300-ephy.patch"
        "0002-arm64-dts-h616-emac1-ac300.patch"
        "0003-net-stmmac-sun8i-h616-emac1.patch"
        "0004-arm64-dts-h616-transpeed-sunxi-gmac.patch"
        "0004-net-phy-xpowers-acx00-backport.patch"
        "0005-clk-sunxi-ng-emac25m-from-pll-periph0.patch"
        "0006-asoc-sun4i-codec-h616-analog-out-defaults.patch"
        "vp9-cedrus-7.0.14.patch"
        "cedrus-wait-dst-fences.patch"
        "cec-restore-phys-addr-hpd.patch"
      ];

      # Union des configurations mesurées sur la H96 et la Transpeed. Le
      # `family_config.json` de nixbian apporte déjà CONFIG_SUN50I_H6_PRCM_PPU=y;
      # ces lignes-ci sont l'Ethernet vendor et ses dépendances. Elles
      # disparaissent avec les patches vendor en profil `spike`.
      vendorExtraConfig = ''
        CONFIG_AC300_PHY=y
        CONFIG_XPOWERS_ACX00_PHY=m
        CONFIG_AW_GMAC=m
        CONFIG_AW_GMAC_MDIO=m
        CONFIG_AW_EPHY=m
        CONFIG_DWMAC_SUN8I=m
        CONFIG_MODULE_ALLOW_BTF_MISMATCH=y
        CONFIG_PWM_SUNXI_ENHANCE=m
      '';

      # Ces symboles ne dépendent d'aucun patch vendor : ils restent dans le
      # profil `spike`. Les bornes ASLR sont obligatoires (nixpkgs sort en 1
      # sans message si `CONFIG_ARCH_MMAP_RND_BITS_MAX` manque), et `kexec`
      # est l'étage 2 de l'installation des box sans slot SD.
      genericExtraConfig = ''
        # ────────────────────────────────────────────────────────────────
        #  kexec — étage 2 de l'installation (nixos-anywhere)
        #
        #  `nixos-anywhere --kexec` charge le noyau de l'installateur par
        #  `kexec_load`. Mesuré sur le noyau déployé (2026-11-19) :
        #  `# CONFIG_KEXEC is not set` → « kexec_load failed: Function not
        #  implemented ».
        #
        #  Ces deux symboles sont dans la configuration de FAMILLE, pas dans
        #  un noyau dérivé : les deux box eMMC (H96, Transpeed) n'ont pas de
        #  slot SD, donc leur seul transport est FEL — à 316 Ko/s. Un payload
        #  minimal (sans `nix`) plus un tarball kexec coûte ~8 min de
        #  transfert ; un payload qui embarque `nix` en coûterait 18. Le
        #  second noyau, lui, coûtait un build de 4 h qui n'était jamais en
        #  cache. Un noyau, une dérivation, un cache.
        #
        #  Contrepartie assumée : `kexec` est compilé pour les kiosques. Il
        #  exige `CAP_SYS_BOOT` (`kernel/kexec_core.c:1117`,
        #  `kexec_load_permitted`) et se coupe à chaud par
        #  `kernel.kexec_load_disabled=1` — posé sur les kiosques, absent du
        #  transport.
        # ────────────────────────────────────────────────────────────────
        CONFIG_KEXEC=y
        CONFIG_KEXEC_FILE=y

        # ────────────────────────────────────────────────────────────────
        #  Bornes de randomisation d'adresse, écrites explicitement
        #
        #  La configuration Armbian est un `savedefconfig` : les symboles
        #  restés à leur valeur par défaut n'y figurent pas. Or nixpkgs
        #  (25.11+) calcule `55-nixos-aslr-entropy.conf` en grepant
        #  `CONFIG_ARCH_MMAP_RND_BITS_MAX` dans
        #  `boot.kernelPackages.kernel.configfile`, et sort en 1 **sans
        #  message** si le motif manque — ce qui ressemble à un échec de
        #  construction aarch64. Mesuré le 2026-11-20 sur le payload FEL de la
        #  H96 (72 dérivations, arrêt sur celle-ci, `builder failed with exit
        #  code 1`, aucun log).
        #
        #  Valeurs arm64 / VA 48 bits pour 7.0.x : celles que `olddefconfig`
        #  matérialise dans la configuration finale.
        # ────────────────────────────────────────────────────────────────
        CONFIG_ARCH_MMAP_RND_BITS=18
        CONFIG_ARCH_MMAP_RND_BITS_MIN=18
        CONFIG_ARCH_MMAP_RND_BITS_MAX=33
        CONFIG_ARCH_MMAP_RND_COMPAT_BITS=11
        CONFIG_ARCH_MMAP_RND_COMPAT_BITS_MIN=11
        CONFIG_ARCH_MMAP_RND_COMPAT_BITS_MAX=16
      '';
    in
    let
      # Armbian copie `patch/kernel/archive/sunxi-7.3/dt_64/*` dans l'arbre
      # avant le build ; `buildKernel` de nixbian ne le fait pas. Un patch de
      # la série 7.3 ajoute `#include "sun50i-h616-gpu-opp.dtsi"` dans le dtsi
      # partagé zero2/zero3, donc le DTB Zero 3 ne compile pas sans ce fichier
      # (mesuré en CI, run 46300409382). Correctif durable : collecter les
      # overlays `dt_64/` dans nixbian.
      spikePatches = [ "${patchDir}/sun50i-h616-gpu-opp-dtsi.patch" ] ++ mediaPatches;

      # Patches de cette couche retenus pour le profil `media`, dans l'ordre
      # mesuré. Audit du 2026-11-30 sur l'arbre 7.3.6 + 743 patches Armbian,
      # appliqués en séquence : 9 des 12 patches vendor passent.
      #  - `sunxi-7.0-veille/0001` (watchdog stop on suspend) est **upstream**
      #    en 7.3.6 : `sunxi_wdt_pm_unregister` est déjà dans `sunxi_wdt.c` ;
      #  - `sunxi-7.0-hdmi-audio/0002` vise `sound/soc/sunxi_v2/`, le pilote
      #    BSP Allwinner : il n'existe que dans la série 6.12, l'arbre
      #    mainline/Armbian n'a que `sound/soc/sunxi/`. L'audio HDMI passe par
      #    `sun4i-i2s` + `sun50i-codec-analog` et les nœuds DTS ci-dessous ;
      #  - les trois patches Ethernet 7.0 (AC300 PHY, `sun8i-h616-emac1`,
      #    `emac-25m`) sont upstream aussi (backlog nixelec #67) ; seul le DTS
      #    Transpeed reste.
      # `vp9-cedrus-7.0.14` n'est pas repris : la série média porte VP9 pour
      # 7.3 et le patch 7.0 ne s'applique plus.
      mediaVendorPatches = map (rel: "${patchDir}/${rel}") [
        "0002-arm64-dts-h616-emac1-ac300.patch"
        "0004-arm64-dts-h616-transpeed-sunxi-gmac.patch"
        "0004-net-phy-xpowers-acx00-backport.patch"
        "0006-asoc-sun4i-codec-h616-analog-out-defaults.patch"
        "cedrus-wait-dst-fences.patch"
        "cec-restore-phys-addr-hpd.patch"
        # `sunxi-7.0-hdmi-audio/0001` (sound-dai-cells) est retiré : la série
        # Armbian 7.3 pose déjà `#sound-dai-cells = <0>` sur le nœud hdmi
        # (`sun50i-h616.dtsi:1399`), et le patch en ajoutait un second —
        # `dtc` refuse alors le DTB (`duplicate_property_names`, CI 46514390680).
        # Le second patch du même dossier visait `sound/soc/sunxi_v2` et était
        # déjà écarté.
        "sunxi-7.0-cec/0001-drm-bridge-dw-hdmi-cec-abort-in-flight-tx-before-gating-the-clock.patch"
        "sunxi-7.0-cec/0002-drm-bridge-dw-hdmi-reprobe-the-connector-when-the-edid-read-fails.patch"
        "sunxi-7.0-h96-max/0001-arm64-dts-allwinner-add-sun50i-h618-h96-max.patch"
        "sunxi-7.0-board-audio/0001-arm64-dts-sun50i-h618-h96-max-enable-hdmi-audio.patch"
        "sunxi-7.0-board-audio/0002-arm64-dts-sun50i-h618-transpeed-enable-hdmi-audio.patch"
        # Le backport AIC8800 a disparu de la série Armbian 7.3 : sans lui, le
        # câblage kbuild ci-dessous pointe un Kconfig absent et `oldconfig`
        # tombe (CI 46513316307). Voir `aic8800-7.3/README.md`.
        "aic8800-7.3/3401-net-wireless-backport-aic8800-sdio-v2025_0926_91c9dae5-mm2.patch"
        # Série éprouvée de `spike/h618-7.3-4k` : c'est elle qui produisait
        # le noyau de la génération 8sa7d… où `wlan0` fonctionnait sur la
        # H96 #2. La réécrire à la main avait fait régresser le WiFi.
        # Le Makefile vendor force le module Bluetooth, qui ne compile pas en
        # 7.3 (`linux/of_gpio.h` supprimé) ; le WiFi n'en dépend pas.
        "aic8800-btlpm-guard/0001-aic8800-disable-btlpm.patch"
        # `strncpy()` sans <linux/string.h>, puis `strncpy()` supprimé en 7.3.
        "aic8800-btlpm-guard/0002-aic8800-fdrv-string-include.patch"
        "aic8800-btlpm-guard/0003-aic8800-fdrv-strscpy.patch"
        # Port cfg80211/ieee80211 7.3 : ops key en wireless_dev, new_sta/
        # del_sta en wdev, cookies mgmt_tx/RoC, link_addr, tdls aplati.
        "aic8800-btlpm-guard/0004-aic8800-fdrv-cfg80211-73.patch"
        "aic8800-btlpm-guard/0005-aic8800-fdrv-cfg80211-73-suite.patch"
        "aic8800-btlpm-guard/0006-aic8800-tdls-ieee80211-73.patch"
        "sunxi-7.0-aic8800-kbuild/0001-net-wireless-wire-aic8800-sdio-into-kbuild.patch"
        "sunxi-7.0-veille/0002-media-rc-sunxi-cir-wake-on-ir.patch"
        "sunxi-7.0-veille/0003-watchdog-core-ignore-user-pings-while-suspended.patch"
        "sunxi-7.0-veille/0004-watchdog-core-stop-pretimeout-hrtimer-on-suspend.patch"
      ];

      # Plans VI DE33 : sans `scaler_mask`, `sun8i_vi_layer_init_one` ne prend
      # que la liste RGB et aucun plan NV12/P010 n'existe côté DRM — Kodi ne
      # peut alors pas utiliser le plan vidéo (mesuré le 2026-11-30 : six
      # plans, tous RGB). Ce patch est l'expérience qui valide ou invalide le
      # scaler DE33 ; voir son en-tête.
      viYuvPatches = [
        "${patchDir}/media-7.3-vi-yuv/0001-drm-sun4i-de33-declare-vi-channels-scalable.patch"
      ];

      # Décompression AFBC côté DE33 (bloc FBD des canaux VI) : sans elle,
      # un buffer AFBC 10 bits (sortie Cedrus VP9/HEVC) ne peut pas être
      # scanné par le display engine. Portage du patch 6.12 de Jernej
      # Skrabec sur 7.3.6 ; voir l'en-tête du patch pour les hunks réécrits
      # (layer->cfg, sun8i_csc_config, saut du format_to_hw en AFBC).
      # 0002 expose les écarts restants au BSP DE33 (format d'entrée, SBS,
      # COLOR, OVL_SIZE source, ligne du scaler) comme paramètres de module.
      afbcPatches = map (rel: "${patchDir}/media-7.3-afbc/${rel}") (
        builtins.filter (l: l != "") (
          lib.splitString "\n" (builtins.readFile "${patchDir}/media-7.3-afbc/series")
        )
      );

      wantedDtbs =
        if spike then
          [ "allwinner/sun50i-h618-orangepi-zero3.dtb" ] ++ boardDtbs
        else
          [
            "allwinner/sun50i-h618-orangepi-zero3.dtb"
            "allwinner/sun50i-h618-transpeed-8k618-t.dtb"
            "allwinner/sun50i-h618-h96-max.dtb"
          ];

      # Compatibilité NixOS 26.11 (7.3.6 + série Armbian 743) : tronc commun
      # des patches locaux, partagé par `measured` et `media` (media n'ajoute
      # que la série 4K/AFBC, measured que le VP9 matériel 7.3).
      #
      # `sun50i-h616-gpu-opp-dtsi.patch` fournit l'include
      # `sun50i-h616-gpu-opp.dtsi` ajouté par
      # `arm64-dts-sun50i-h616-orangepi-zero-add-gpu-opp.patch` (série 743) :
      # sans lui `make dtbs` échoue en « fatal error: sun50i-h616-gpu-opp.dtsi
      # No such file or directory » (CI 51937482277, noyau measured npcqx9rp).
      # Il était jusque-là porté par `spikePatches` (spike/media) et manquait
      # au profil measured.
      #
      # Les quatre patches adaptés dans `patches/26.11/` conservent les originaux
      # 7.0 intacts pour la parité 26.05 : EMAC1 réduit aux 2 apports absents
      # de 7.3.6 (syscon 0x34 + compatible `allwinner,sun50i-h616-emac1`,
      # le reset après init PHY étant déjà dans la série Armbian), VP9 cedrus,
      # watchdog sunxi stop-on-suspend et horloge AHUB rate*1024.
      # `0001-net-phy-add-ac300-ephy.patch` et
      # `0005-clk-sunxi-ng-emac25m-from-pll-periph0.patch` sont jetés sous
      # 26.11 : leurs équivalents Armbian (`drv-net-phy-ac300-phy-add.patch`,
      # `clk-sunxi-ng-h616-fix-the-emac-25m-clock-parent-and-divider.patch`)
      # sont déjà dans la série 743. `sunxi-7.0-hdmi-audio/0001` est jeté pour
      # la même raison (`#sound-dai-cells` déjà posé, doublon refusé par dtc).
      isNixos2611 = pkgs.lib.versionAtLeast (pkgs.lib.trivial.release or "0") "26.11";
      common2611Patches =
        map (path: "${patchDir}/${path}") [
          "sun50i-h616-gpu-opp-dtsi.patch"
          "0002-arm64-dts-h616-emac1-ac300.patch"
          "0004-arm64-dts-h616-transpeed-sunxi-gmac.patch"
          "0004-net-phy-xpowers-acx00-backport.patch"
          "0006-asoc-sun4i-codec-h616-analog-out-defaults.patch"
          "cedrus-wait-dst-fences.patch"
          "cec-restore-phys-addr-hpd.patch"
          "sunxi-7.0-cec/0001-drm-bridge-dw-hdmi-cec-abort-in-flight-tx-before-gating-the-clock.patch"
          "sunxi-7.0-cec/0002-drm-bridge-dw-hdmi-reprobe-the-connector-when-the-edid-read-fails.patch"
          "sunxi-7.0-h96-max/0001-arm64-dts-allwinner-add-sun50i-h618-h96-max.patch"
          "sunxi-7.0-board-audio/0001-arm64-dts-sun50i-h618-h96-max-enable-hdmi-audio.patch"
          "sunxi-7.0-board-audio/0002-arm64-dts-sun50i-h618-transpeed-enable-hdmi-audio.patch"
          # Backport AIC8800 absent de la série 7.3 + gardes 7.3 éprouvées dans
          # `media`, avant le câblage kbuild (voir `aic8800-7.3/README.md`).
          "aic8800-7.3/3401-net-wireless-backport-aic8800-sdio-v2025_0926_91c9dae5-mm2.patch"
          "aic8800-btlpm-guard/0001-aic8800-disable-btlpm.patch"
          "aic8800-btlpm-guard/0002-aic8800-fdrv-string-include.patch"
          "aic8800-btlpm-guard/0003-aic8800-fdrv-strscpy.patch"
          "aic8800-btlpm-guard/0004-aic8800-fdrv-cfg80211-73.patch"
          "aic8800-btlpm-guard/0005-aic8800-fdrv-cfg80211-73-suite.patch"
          "aic8800-btlpm-guard/0006-aic8800-tdls-ieee80211-73.patch"
          "sunxi-7.0-aic8800-kbuild/0001-net-wireless-wire-aic8800-sdio-into-kbuild.patch"
          "sunxi-7.0-veille/0002-media-rc-sunxi-cir-wake-on-ir.patch"
          "sunxi-7.0-veille/0003-watchdog-core-ignore-user-pings-while-suspended.patch"
          "sunxi-7.0-veille/0004-watchdog-core-stop-pretimeout-hrtimer-on-suspend.patch"
          "sunxi-7.0-veille/0005-arm64-dts-sun50i-h618-transpeed-keep-power-in-suspend.patch"
        ]
        # Quatre patchs adaptés à 7.3.6, intercalés dans l'ordre mesuré.
        ++ [
          "${patch2611Dir}/0003-net-stmmac-sun8i-h616-emac1-7.3.patch"
          "${patch2611Dir}/0002-ASoC-sunxi-ahub-verify-the-module-clock-7.3.patch"
          "${patch2611Dir}/0001-watchdog-sunxi-stop-on-suspend-7.3.patch"
        ];
      # VP9 matériel : la série média 4K porte déjà son propre VP9 7.3, donc
      # seul `measured` reprend le portage 7.0.14 adapté à 7.3.6.
      measuredOnly2611Patches = [ "${patch2611Dir}/vp9-cedrus-7.3.patch" ];
      mediaOnly2611Patches = mediaPatches ++ viYuvPatches ++ (if afbc then afbcPatches else [ ]);

      effectivePatches =
        if spike then
          boardPatches ++ spikePatches
        else if isNixos2611 then
          common2611Patches ++ (if media then mediaOnly2611Patches else measuredOnly2611Patches)
        else if media then
          mediaVendorPatches ++ spikePatches ++ viYuvPatches ++ (if afbc then afbcPatches else [ ])
        else
          localPatches ++ vendorPatches;

      kernelBase = helpers.buildKernel {
        inherit meta;
        extraConfig = (if spike then "" else vendorExtraConfig) + genericExtraConfig + extraConfig;
        extraPatches = effectivePatches;
        # En spike, les DTS Transpeed et H96 ne viennent pas des patches
        # vendor laissés de côté : ils sont demandés explicitement par la
        # cible (boardDtbs), sinon l'image est construite sans DTB.
        dtb_list = wantedDtbs;
        configMode = "armbian";
      };

      # Compatibilité NixOS 26.11 (branche spike uniquement) : `build.nix`
      # lance `make clean` (qui efface `arch/arm64/boot/dts/*.dtb`) avant la
      # queue de `postInstall` où nixbian (pin inchangé) les installe encore.
      # On copie les DTB au début de `postInstall`, avant `make clean`, et on
      # retire les lignes `install -D` obsolètes de la queue nixbian.
      kernel = kernelBase.overrideAttrs (
        final: prev:
        let
          arch = pkgs.stdenv.hostPlatform.linuxArch;
          dtbOld = map (
            d: ''install -D -m 0444 "$buildRoot/arch/${arch}/boot/dts/${d}" "$out/dtbs/${d}"''
          ) wantedDtbs;
          dtbEarly = lib.concatMapStrings (d: ''
            install -D -m 0444 "$buildRoot/arch/${arch}/boot/dts/${d}" "$out/dtbs/${d}"
          '') wantedDtbs;
        in
        {
          postInstall =
            dtbEarly + builtins.replaceStrings dtbOld (lib.map (_: "") wantedDtbs) (prev.postInstall or "");
        }
      );
    in
    kernel
    // {
      # Le garde-fou HavenOS (`cedrus-vp9-guard.nix`) vérifie la présence des
      # patches VP9/fencing dans le noyau du kiosque. Sous le modèle B ils sont
      # dans cette couche, donc on les expose ici. En spike, la série n'est
      # pas portée : la liste est vide, et le garde-fou doit donc être
      # suspendu sur une image de banc.
      passthru = (kernel.passthru or { }) // {
        patches = effectivePatches;
        linuxFamily = "sunxi64";
        platformKey = "sunxi64-edge";
        branch = base.branch or "linux-7.0.y";
        inherit profile;
      };
    };
in
{
  # Noyau de famille, avec un fragment de configuration optionnel. Exposé pour
  # les noyaux dérivés d'un consommateur (HavenOS : noyau de transport FEL, qui
  # a besoin de CONFIG_KEXEC sans imposer un rebuild du noyau des kiosques).
  # Les patches et la configuration mesurée restent ici : un patch, une couche.
  flake.lib.mkSunxi64Kernel =
    {
      pkgs,
      extraConfig ? "",
      profile ? "measured",
    }:
    familyKernel { inherit pkgs extraConfig profile; };

  # Noyau de banc 7.3 : série Armbian seule, sans patch vendor. Exposé comme
  # dérivation pour que la CI puisse le construire sans passer par une image.
  flake.packages.aarch64-linux.kernel-sunxi64-spike = familyKernel {
    pkgs = inputs.nixpkgs.legacyPackages.aarch64-linux;
    profile = "spike";
  };

  # Noyau visé par le kiosque 4K : base 7.3.6 + les patches vendor qui
  # s'appliquent encore + la série média. Ses trois DTB (Zero 3, Transpeed,
  # H96 — ce dernier créé par le patch board) sont dans la même dérivation,
  # contrairement au profil `spike` qui les attend de sa cible.
  flake.packages.aarch64-linux.kernel-sunxi64-media = familyKernel {
    pkgs = inputs.nixpkgs.legacyPackages.aarch64-linux;
    profile = "media";
  };

  # Variante experimentale : le meme noyau media, plus le decompresseur AFBC
  # des canaux VI. Ne pas l'installer pour mesurer : elle ne sort pas d'image
  # au 2026-12-02 (voir `afbc` ci-dessus et backlog #70).
  flake.packages.aarch64-linux.kernel-sunxi64-media-afbc = familyKernel {
    pkgs = inputs.nixpkgs.legacyPackages.aarch64-linux;
    profile = "media";
    afbc = true;
  };

  # Variante H96 #2 : la configuration Armbian 7.3 laisse `CONFIG_WLAN`
  # désactivé, donc le backport AIC8800 pourtant présent dans
  # `mediaVendorPatches` ne compile aucun `.ko` (`wlan0` n'existe pas, le
  # supplicant part en `start-limit-hit`). Variante dédiée pour ne pas changer
  # le noyau partagé des autres bancs 4K (H96 #3, Zero 3).
  flake.packages.aarch64-linux.kernel-sunxi64-media-afbc-aic8800 = familyKernel {
    pkgs = inputs.nixpkgs.legacyPackages.aarch64-linux;
    profile = "media";
    afbc = true;
    extraConfig = ''
      # Linux 7.3.6 (`drivers/net/wireless/Kconfig:6`) déclare `menuconfig WLAN`
      # en `bool` (et non tristate) : `CONFIG_WLAN=m` est invalide. `make
      # oldconfig` rejette la valeur, repart en `Restart config...` puis
      # retombe sur le défaut `y` en proposant les symboles `(NEW)` en
      # interactif (stdin EOF côté builder 26.11, CI 51937482277 :
      # `.config:2906:warning: symbol value 'm' invalid for WLAN`).
      # `CONFIG_WLAN=y` est la seule valeur valide pour ouvrir le sous-arbre
      # Wireless LAN sans redémarrage de Kconfig ; le module AIC8800 reste `m`.
      CONFIG_WLAN=y
      CONFIG_AIC_SDIO_WLAN_SUPPORT=y
      CONFIG_AIC8800_WLAN_SUPPORT=m
      # Le sous-module Bluetooth n'est pas utilisé sur cette box et casse le
      # build 7.3 sur `linux/of_gpio.h` (supprimé du noyau) — le retirer.
      CONFIG_AIC8800_BTLPM_SUPPORT=n
      CONFIG_AIC_FW_PATH="/run/current-system/firmware/aic8800_sdio"
    '';
  };

  # Variantes par cible : changer le DTB change la dérivation, donc chacune a
  # la sienne. La Transpeed a son DTS dans l'arbre 7.3 ; le H96 non — son DTS
  # est un patch board de cette couche (`sunxi-7.0-h96-max`), vérifié
  # s'appliquer sans rejet sur 7.3.6 + 743 patchs Armbian.
  flake.packages.aarch64-linux.kernel-sunxi64-spike-transpeed = familyKernel {
    pkgs = inputs.nixpkgs.legacyPackages.aarch64-linux;
    profile = "spike";
    boardDtbs = [ "allwinner/sun50i-h618-transpeed-8k618-t.dtb" ];
    # Ethernet : le DTS 7.3 n'a aucun nœud `emac1`. Deux patchs, dans l'ordre —
    # le second référence `ac300_pwm_clk` et `ephy_calib`, créés par le premier.
    boardPatches = [
      ../patches/kernel/spike-7.3-transpeed-eth/0001-arm64-dts-h616-emac1-ac300.patch
      ../patches/kernel/spike-7.3-transpeed-eth/0002-arm64-dts-h616-transpeed-sunxi-gmac-7.3.patch
    ];
  };

  flake.packages.aarch64-linux.kernel-sunxi64-spike-h96 = familyKernel {
    pkgs = inputs.nixpkgs.legacyPackages.aarch64-linux;
    profile = "spike";
    boardPatches = [
      ../patches/kernel/sunxi-7.0-h96-max/0001-arm64-dts-allwinner-add-sun50i-h618-h96-max.patch
    ];
    boardDtbs = [ "allwinner/sun50i-h618-h96-max.dtb" ];
  };

  flake.nixosModules = {
    # Socle veille/réveil : contrat dans nixelec-common, la couche famille
    # apporte les sources mesurées (IR, WoL).
    power = inputs.nixelec-common.nixosModules.power;

    # Family base: nixbian + sunxi64 quirks (GPU, HDMI audio, console).
    # Le noyau est produit ici, plus par nixbian (modèle B).
    sunxi64 =
      {
        lib,
        pkgs,
        ...
      }:
      {
        imports = [
          inputs.nixbian.nixosModules.nixbian
          inputs.nixelec-common.nixosModules.video-codecs
          ../modules/family/sunxi64.nix
        ];

        nixelec.kernelPackage = lib.mkDefault (familyKernel {
          inherit pkgs;
        });
        # Le garde-fou HavenOS vérifie cette liste ; sous le modèle B le noyau
        # de famille porte ces patches, mais on les déclare aussi ici pour que
        # le repli nixbian et le garde-fou restent cohérents.
        hardware.nixbian.extraPatches = lib.mkForce [
          ../patches/kernel/vp9-cedrus-7.0.14.patch
          ../patches/kernel/cedrus-wait-dst-fences.patch
          ../patches/kernel/cec-restore-phys-addr-hpd.patch
        ];
      };

    # Board: Orange Pi Zero 3 (H618). Le noyau de famille porte les patches
    # VP9/cedrus/CEC ; la carte n'ajoute que ses données et ses services.
    orangepizero3 =
      { ... }:
      {
        imports = [
          inputs.self.nixosModules.sunxi64
          ../modules/boards/orangepizero3.nix
        ];
      };

    # Board: Transpeed 8K618-T (H618 TV box, board entry local to nixbian).
    transpeed-8k618-t =
      { ... }:
      {
        imports = [
          inputs.self.nixosModules.sunxi64
          ../modules/boards/transpeed-8k618-t.nix
        ];
      };

    # Board: H96 Max H618 (H618 TV box, eMMC only, board entry local to nixbian).
    h96-max-h618 =
      { ... }:
      {
        imports = [
          inputs.self.nixosModules.sunxi64
          ../modules/boards/h96-max-h618.nix
        ];
      };

    # Driver-agnostic WPA client: wpa_supplicant + PSK rendered from a secret
    # file at boot. No driver, no firmware, no PSK in the store.
    # Implementation in nixelec-common; the option name is unchanged
    # (`nixelec.wifiClient`), so this is a pure re-export.
    wifi-client = inputs.nixelec-common.nixosModules.wifi-client;

    # UWE5622 WiFi: driver, firmware, wpa_supplicant. Disabled by default.
    # The wrapper imports the common client; the module itself only provides
    # the out-of-tree driver and its firmware.
    wifi-uwe5622 =
      { ... }:
      {
        imports = [
          inputs.nixelec-common.nixosModules.wifi-client
          ../modules/services/wifi-uwe5622.nix
        ];
      };

    # Allwinner SD image: U-Boot at offset 8 KiB, extlinux, DTB.
    sd-image = ../modules/image/sunxi-sd.nix;

    # Racine sur eMMC : contrat dans nixelec-common (fileSystems."/" par
    # etiquette, bootloader-agnostique). Cette couche ajoute les outils de banc
    # (bench) que les configurations installees utilisaient.
    emmc-root =
      { pkgs, ... }:
      {
        imports = [ inputs.nixelec-common.nixosModules.emmc-root ];
        nixelec.emmc.extraPackages = [ (pkgs.callPackage ../packages/bench { }) ];
      };

    # MAC déterministe dérivée de la SID, pour les cartes qui n'ont aucune
    # adresse gravée en usine (les deux H618 de ce dépôt).
    mac-from-sid = ../modules/system/mac-from-sid.nix;

    # Afficheur facade 7 segments FD650/FD655 (2 fils bit-banges), en espace
    # utilisateur. Desactive par defaut : un afficheur ne doit pas pouvoir
    # casser un boot. Broches et protocole mesures : docs/affichage-facade.md.
    front-panel = inputs.nixelec-common.nixosModules.front-panel;

    # Profil de dalle H96 Max H618, donnee de carte et non de flotte : la
    # couche carte le fournit aux configurations qui l'importent (bring-up
    # eMMC et composition kiosque). Le contrat fd6xx reste dans
    # nixelec-common ; ce module ne fait que poser les valeurs mesurees.
    h96-max-h618-front-panel = {
      imports = [ inputs.nixelec-common.nixosModules.front-panel ];
      nixelec.frontPanel = {
        enable = true;
        chip = "/dev/gpiochip1";
        clk = 226;
        dat = 227;
        pushPull = true;
        text = "H96";
        layout = {
          digits = 5;
          digitBase = 104; # 0x68
          digitStride = 2;
        };
        # Dalle mesurée le 2026-11-23, icône par icône (`fd6xx scan --addr 0x66`)
        # puis confirmée à l'écran : sept icônes sur l'octet 0x66, dans cet
        # ordre de bits. Ce n'est PAS l'écriture de 0x66 qui éteint la dalle —
        # c'est la valeur `0x7f` qui porte les sept bits à la fois (mesuré le
        # 2026-11-25 : `--bit 102:16` allume le colon, `--bit 102:32` allume
        # lan, sans toucher aux chiffres). Un bit isolé s'écrit normalement.
        layout.icons = {
          alarm = {
            address = 102; # 0x66
            mask = 1;
          };
          usb = {
            address = 102;
            mask = 2;
          };
          pause = {
            address = 102;
            mask = 4;
          };
          play = {
            address = 102;
            mask = 8;
          };
          colon = {
            address = 102;
            mask = 16; # 0x10 — le « : » entre HH et MM
          };
          lan = {
            address = 102;
            mask = 32; # 0x20
          };
          wifi = {
            address = 102;
            mask = 64; # 0x40
          };
        };
        # Rien d'allumé en permanence : les icônes d'état sont pilotées par
        # `front-panel-clock` (lan = `operstate` de eth0, wifi = association
        # de wlan0), et le colon clignote une seconde sur deux.
        icons = [ ];
        status = {
          enable = true;
          ethernetIcon = "lan";
          wifiIcon = "wifi";
        };
        clock = {
          enable = true;
          colonIcon = "colon";
        };
      };
    };

    # Profil de dalle Transpeed 8K618-T : même protocole 2 fils que la H96,
    # mais 4 positions, adresse 0x68 à gauche et pas de pull-up interne.
    # La colonne et les icônes viennent de la table vendor ; seuls les
    # chiffres et l'horloge sont utilisés au boot, les icônes restant à
    # mesurer sur cette dalle.
    transpeed-8k618-t-front-panel = {
      imports = [ inputs.nixelec-common.nixosModules.front-panel ];
      nixelec.frontPanel = {
        enable = true;
        chip = "/dev/gpiochip1";
        clk = 267;
        dat = 268;
        pushPull = true;
        leftToRight = true;
        text = "8618";
        layout = {
          digits = 4;
          digitBase = 104; # 0x68
          digitStride = 2;
        };
        # Aucune icône n'obéit à l'écriture par adresse sur cette dalle : le
        # 2026-11-26, les huit bits de 0x66, puis 0x7f, puis le point décimal
        # des quatre positions, puis les bits de 0x70 et 0x72 n'ont rien
        # produit à l'écran. Le mode bloc du vendor (`0x40` puis `0xC0|addr`)
        # est désormais dans `fd6xx burst` et n'a rien changé non plus : la
        # dalle n'accepte des trames que ~2 min après un cycle secteur, puis
        # plus rien (mesure 2026-11-26, `docs/affichage-facade.md` §8). La
        # cause reste inexpliquée — la dalle n'est pas cassée, tout ce qui suit
        # devra être rétabli.
        icons = [ ];
        # Pas d'icônes d'état tant que les masques ne sont pas mesurés : les
        # assertions du module exigent que les noms existent dans layout.icons.
        status = {
          ethernetIcon = null;
          wifiIcon = null;
        };
        # Horloge coupée À TITRE PROVISOIRE : la dalle n'affiche plus que des
        # trames isolées, donc une heure figée à celle du boot est pire qu'une
        # dalle éteinte, et la boucle de 1 s réécrit dans le vide. À RÉTABLIR
        # (clock.enable = true, colonIcon = "colon" une fois la colonne
        # mesurée) dès que la cause du silence sera trouvée.
        clock = {
          enable = false;
          colonIcon = null;
        };
      };
    };

    # IR : tables, fusion, gardes et keymap dans nixelec-common ; cette couche
    # apporte le recepteur sunxi-ir et l'overlay qui active ir@7040000.
    ir =
      { pkgs, ... }:
      {
        _module.args.dtOverlay = inputs.nixelec-common.lib { inherit pkgs; };
        imports = [
          inputs.nixelec-common.nixosModules.ir
          ../modules/services/ir.nix
        ];
      };
  };
}
