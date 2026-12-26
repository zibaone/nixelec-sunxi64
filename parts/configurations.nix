{ inputs, self, ... }:

let
  # Branche spike 26.11 : injecte le module de compatibilité dans toutes les
  # configurations sans modifier les épingles ni main.
  mkSystem =
    args:
    inputs.nixpkgs.lib.nixosSystem (
      args
      // {
        # `nixbian` est consommé par 2611-compat.nix (contrat modules.cer)
        # sans toucher à l'épingle ni aux specialArgs des consommateurs.
        specialArgs = { inherit (inputs) nixbian; };
        modules = [ ../modules/system/2611-compat.nix ] ++ args.modules;
      }
    );
in

{
  # Référence de la carte : noyau nixbian, DTB, U-Boot, image SD. Aucun
  # lecteur — la couche kiosque vit dans `nixelec-kiosk`.
  flake.nixosConfigurations.orangepizero3 = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.orangepizero3
      self.nixosModules.sd-image
      ../examples/zero3-base.nix
    ];
  };

  # Même carte avec le pilote UWE5622 : le CI construit et pousse la closure du
  # pilote et du firmware. Pas de SSID/PSK, donc wpa_supplicant ne démarre pas.
  flake.nixosConfigurations.orangepizero3-cache = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.orangepizero3
      self.nixosModules.wifi-uwe5622
      self.nixosModules.sd-image
      ../examples/zero3-cache.nix
    ];
  };

  # Transpeed 8K618-T (box H618) : même socle, board fournie par nixbian
  # (`local_boards`) faute d'entrée Armbian. Référence pour le bring-up SD.
  flake.nixosConfigurations.transpeed-8k618-t = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.transpeed-8k618-t
      self.nixosModules.sd-image
      self.nixosModules.wifi-client
      ../examples/transpeed-base.nix
    ];
  };

  flake.packages.aarch64-linux.orangepizero3-sd-image =
    self.nixosConfigurations.orangepizero3.config.system.build.sdImage;

  # Banc 7.3 (gate G0) : même carte que `orangepizero3`, noyau `spike` —
  # série Armbian 7.3 seule, sans les patches vendor 7.0. Image SD jetable,
  # jamais déployée.
  flake.nixosConfigurations."orangepizero3-73" = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.orangepizero3
      self.nixosModules.sd-image
      ../examples/zero3-base.nix
      {
        nixelec.kernelPackage = self.packages.aarch64-linux.kernel-sunxi64-spike;
        # G2 (4K50 Main10) : un DPB P010 4K ne tient pas dans 256 Mio.
        # `mkAfter` et non `mkForce` : forcer la liste remplaçait tous les
        # paramètres hérités, y compris `console=ttyS0` — l'entrée extlinux
        # s'est retrouvée avec `init=… cma=512M` seulement, et la box bootait
        # sans rien dire sur la série (mesuré le 2026-11-30). Ajouter garde le
        # reste et impose quand même cma=512M, qui passe en dernier.
        boot.kernelParams = inputs.nixpkgs.lib.mkAfter [
          "console=ttyS0,115200"
          "cma=512M"
        ];
        # Accès de secours du banc : la config nue n'hérite pas des clés de
        # l'image kiosque, et `/etc/ssh/authorized_keys.d/root` disparaîtrait
        # au premier boot — verrouillage sans console série.
        users.users.root.openssh.authorizedKeys.keys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPCKiX8XOgBhT9fo8J+/h79CV6UkhnAM1d4TOcDhzomi m@acer-aspire"
        ];
      }
    ];
  };

  # Banc avec le noyau `media` (celui que visera le kiosque 4K) : même base que
  # `orangepizero3-73`, seul le noyau change. Sert à mesurer les plans VI et
  # l'AFBC sans toucher au banc de référence, qui garde le noyau spike.
  flake.nixosConfigurations."orangepizero3-media" = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.orangepizero3
      self.nixosModules.sd-image
      ../examples/zero3-base.nix
      ../modules/bench-kodi.nix
      {
        nixelec.kernelPackage = self.packages.aarch64-linux.kernel-sunxi64-media;
        # Le Kodi à mesurer : `kodi-kiosk`, exactement ce que consomme le
        # profil `kodi-standalone` de la flotte — pas le `kodi` générique, qui
        # est construit contre un autre nixpkgs (overlay kiosque absent) et ne
        # se comporte pas pareil (serveur web notamment).
        nixelec.benchKodi.enable = true;
        nixelec.benchKodi.package = inputs.v4l2request.packages.aarch64-linux.kodi-kiosk;
        # Banc en etat valide : decode en P010 lineaire et scanout par le
        # plan VI, ce qui est prouve. L'AFBC reste experimental et se teste
        # avec `kernel-sunxi64-media-afbc` (backlog #70).
        nixelec.benchKodi.afbc = false;
        boot.kernelParams = inputs.nixpkgs.lib.mkAfter [
          "console=ttyS0,115200"
          "cma=512M"
        ];
        users.users.root.openssh.authorizedKeys.keys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPCKiX8XOgBhT9fo8J+/h79CV6UkhnAM1d4TOcDhzomi m@acer-aspire"
        ];
      }
    ];
  };

  flake.packages.aarch64-linux."orangepizero3-media-toplevel" =
    self.nixosConfigurations."orangepizero3-media".config.system.build.toplevel;

  # Variante experimentale : meme banc, noyau avec decompresseur AFBC et Kodi
  # qui demande des buffers AFBC au decodeur. Sert uniquement a valider le
  # bloc FBD des canaux VI ; ne pas deployer (backlog #70).
  flake.nixosConfigurations."orangepizero3-media-afbc" = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.orangepizero3
      self.nixosModules.sd-image
      self.nixosModules.wifi-uwe5622
      ../examples/zero3-base.nix
      ../modules/bench-kodi.nix
      {
        nixelec.kernelPackage = self.packages.aarch64-linux.kernel-sunxi64-media-afbc;
        nixelec.benchKodi.enable = true;
        nixelec.benchKodi.package = inputs.v4l2request.packages.aarch64-linux.kodi-kiosk;
        nixelec.benchKodi.afbc = true;
        # WiFi UWE5622 du banc : evite le RJ45 en direct. Le pilote et le
        # microcode viennent de la couche ; l'association reste hors magasin :
        # le fichier de reseaux est lu au demarrage et peut etre depose apres
        # l'installation (aucun PSK dans le store Nix).
        nixelec.wifi = {
          enable = true;
          networksFile = "/var/lib/wifi/wpa_supplicant.conf";
        };
        boot.kernelParams = inputs.nixpkgs.lib.mkAfter [
          "console=ttyS0,115200"
          "cma=512M"
        ];
        users.users.root.openssh.authorizedKeys.keys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPCKiX8XOgBhT9fo8J+/h79CV6UkhnAM1d4TOcDhzomi m@acer-aspire"
        ];
      }
    ];
  };

  flake.packages.aarch64-linux."orangepizero3-media-afbc-toplevel" =
    self.nixosConfigurations."orangepizero3-media-afbc".config.system.build.toplevel;

  # Contrôle du bisect ouverture 2026-12-02 : meme banc, meme Kodi, mais le
  # noyau spike (7.3.6 + serie Armbian seule, sans les 28 patches media ni le
  # patch VI). Sert a decider si le blocage KMS (`drm_crtc_commit_wait`) vient
  # de nos ajouts ou de 7.3 lui-meme.
  flake.nixosConfigurations."orangepizero3-73-bench" = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.orangepizero3
      self.nixosModules.sd-image
      ../examples/zero3-base.nix
      ../modules/bench-kodi.nix
      {
        nixelec.kernelPackage = self.packages.aarch64-linux.kernel-sunxi64-spike;
        nixelec.benchKodi.enable = true;
        nixelec.benchKodi.package = inputs.v4l2request.packages.aarch64-linux.kodi-kiosk;
        boot.kernelParams = inputs.nixpkgs.lib.mkAfter [
          "console=ttyS0,115200"
          "cma=512M"
        ];
        users.users.root.openssh.authorizedKeys.keys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPCKiX8XOgBhT9fo8J+/h79CV6UkhnAM1d4TOcDhzomi m@acer-aspire"
        ];
      }
    ];
  };

  flake.packages.aarch64-linux."orangepizero3-73-bench-toplevel" =
    self.nixosConfigurations."orangepizero3-73-bench".config.system.build.toplevel;

  # Banc 7.3 sur la Transpeed 8K618-T : son DTS est déjà dans l'arbre
  # Armbian `sunxi-7.3` (`sun50i-h618-transpeed-8k618-t.dts`), donc aucune
  # patch board à porter — contrairement au H96, dont le DTS est un patch
  # nixelec `sunxi-7.0-h96-max` absent du profil spike.
  flake.nixosConfigurations."transpeed-73" = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.transpeed-8k618-t
      self.nixosModules.wifi-client
      self.nixosModules.sd-image
      ../examples/transpeed-base.nix
      {
        nixelec.kernelPackage = self.packages.aarch64-linux.kernel-sunxi64-spike-transpeed;
        # `mkAfter` et non `mkForce` : forcer la liste remplaçait tous les
        # paramètres hérités, y compris `console=ttyS0` — l'entrée extlinux
        # s'est retrouvée avec `init=… cma=512M` seulement, et la box bootait
        # sans rien dire sur la série (mesuré le 2026-11-30). Ajouter garde le
        # reste et impose quand même cma=512M, qui passe en dernier.
        boot.kernelParams = inputs.nixpkgs.lib.mkAfter [
          "console=ttyS0,115200"
          "cma=512M"
        ];
        # Le chargeur de ces box ne sait pas décompresser un initrd zstd :
        # `booti` répond « Wrong Ramdisk Image Format » et une entrée extlinux
        # ne démarre jamais (mesuré sur la H96 le 2026-11-30 ; le système 7.0
        # qui bootait avait, lui, un initrd gzip). NixOS compresse en zstd par
        # défaut : on force gzip pour cette famille.
        boot.initrd.compressor = "gzip";
        # Banc sans Kodi ni écran : les services du kiosque hérités de la base
        # attendent 180 s le JSON-RPC de Kodi puis échouent, ce qui retarde
        # `multi-user.target` de trois minutes à chaque boot (mesuré le
        # 2026-11-30). Ils n'ont rien à faire sur un banc.
        systemd.services.kodi-addons.enable = false;
        systemd.services.kodi-settings.enable = false;
        systemd.services.kodi-cec-defaults.enable = false;
        # Banc : console série en accès de secours, comme la cible H96.
        systemd.services."serial-getty@ttyS0".enable = true;
        services.getty.autologinUser = "root";
        users.users.root.openssh.authorizedKeys.keys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPCKiX8XOgBhT9fo8J+/h79CV6UkhnAM1d4TOcDhzomi m@acer-aspire"
        ];
      }
    ];
  };

  flake.packages.aarch64-linux."transpeed-73-sd-image" =
    self.nixosConfigurations."transpeed-73".config.system.build.sdImage;

  # Banc 7.3 sur la H96 Max H618. La box n'a pas de slot SD : l'image ne sert
  # pas à flasher mais à transporter la closure vers l'eMMC. Son DTS n'existe
  # pas dans l'arbre 7.3, il vient du patch board `sunxi-7.0-h96-max`, que
  # `kernel-sunxi64-spike-h96` applique.
  # Limite assumée : le profil spike ne porte pas les patches Ethernet vendor
  # (AC300/EMAC1), donc cette image boote sans réseau — elle prouve le DTS sur
  # 7.3, elle ne rend pas la box pilotable à distance.
  flake.nixosConfigurations."h96-max-618-73" = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.h96-max-h618
      self.nixosModules.sd-image
      # La box n'a pas de slot SD : la racine est la eMMC, étiquetée
      # `nixelec-h96` (c'est ce que porte son système 7.0). `sd-image` déclare
      # `root=LABEL=nixos`, donc on impose la bonne étiquette en dernier — le
      # noyau retient le dernier `root=`. Sans ça l'initrd cherche une carte SD
      # inexistante et la box panique (mesuré le 2026-11-30, silencieusement
      # parce que `console=` avait sauté avec).
      self.nixosModules.mac-from-sid
      ../examples/h96-max-base.nix
      {
        nixelec.kernelPackage = self.packages.aarch64-linux.kernel-sunxi64-spike-h96;
        # `mkAfter` et non `mkForce` : forcer la liste remplaçait tous les
        # paramètres hérités, y compris `console=ttyS0` — l'entrée extlinux
        # s'est retrouvée avec `init=… cma=512M` seulement, et la box bootait
        # sans rien dire sur la série (mesuré le 2026-11-30). Ajouter garde le
        # reste et impose quand même cma=512M, qui passe en dernier.
        boot.kernelParams = inputs.nixpkgs.lib.mkAfter [
          "root=LABEL=nixelec-h96"
          "console=ttyS0,115200"
          "cma=512M"
        ];
        # U-Boot 2025.04 de la box ne décompresse pas un initrd zstd : il répond
        # « Wrong Ramdisk Image Format » et l'entrée extlinux ne démarre jamais
        # (mesuré le 2026-11-30 ; le système 7.0 qui bootait avait un initrd
        # gzip). NixOS compresse en zstd par défaut : on force gzip ici.
        boot.initrd.compressor = "gzip";
        # Banc sans Kodi ni écran : les services du kiosque hérités de
        # `h96-max-base.nix` attendent 180 s le JSON-RPC de Kodi puis échouent,
        # ce qui retarde `multi-user.target` de trois minutes à chaque boot
        # (mesuré le 2026-11-30). Ils n'ont rien à faire sur un banc.
        systemd.services.kodi-addons.enable = false;
        systemd.services.kodi-settings.enable = false;
        systemd.services.kodi-cec-defaults.enable = false;
        # Banc sans écran : la console série est le seul accès quand le réseau
        # ne monte pas. Sans getty, le boot finit dans le silence et la box est
        # perdue jusqu'au cycle d'alimentation (mesuré le 2026-11-30).
        systemd.services."serial-getty@ttyS0".enable = true;
        services.getty.autologinUser = "root";
        users.users.root.openssh.authorizedKeys.keys = [
          "ssh-ed25519 AAAAC3NzaC1lZDI1NTE5AAAAIPCKiX8XOgBhT9fo8J+/h79CV6UkhnAM1d4TOcDhzomi m@acer-aspire"
        ];
      }
    ];
  };

  flake.packages.aarch64-linux."h96-max-618-73-sd-image" =
    self.nixosConfigurations."h96-max-618-73".config.system.build.sdImage;

  flake.packages.aarch64-linux."orangepizero3-73-sd-image" =
    self.nixosConfigurations."orangepizero3-73".config.system.build.sdImage;

  flake.packages.aarch64-linux.transpeed-8k618-t-sd-image =
    self.nixosConfigurations.transpeed-8k618-t.config.system.build.sdImage;

  # H96 Max H618 (box eMMC-only). Même socle, board nixbian locale ; le DTS
  # vient du patch nixbian `kernel/sunxi-7.0-h96-max` (aucun DTS amont).
  flake.nixosConfigurations.h96-max-h618 = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.h96-max-h618
      self.nixosModules.sd-image
      ../examples/h96-max-base.nix
    ];
  };

  flake.packages.aarch64-linux.h96-max-h618-sd-image =
    self.nixosConfigurations.h96-max-h618.config.system.build.sdImage;

  # Variantes eMMC : machine installée sur sa eMMC, pas une image SD.
  #
  # Sans `sd-image`, deux choses changent et c'est le but : `fileSystems."/"`
  # est déclaré par `emmc-root` sur une étiquette propre à la machine, et le
  # label système devient la date+rev au lieu de `sd-card-…` — il ne ment plus
  # sur ce qui tourne. Le DTB, lui, reste fourni par `hardware.deviceTree`
  # (nixbian), donc `FDT` apparaît toujours dans l'extlinux généré.
  flake.nixosConfigurations.transpeed-8k618-t-emmc = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.transpeed-8k618-t
      self.nixosModules.wifi-client
      self.nixosModules.emmc-root
      self.nixosModules.mac-from-sid
      # Afficheur facade : profil de carte (fd6xx + module commun), avec
      # les valeurs Transpeed. Le contrat reste dans nixelec-common.
      self.nixosModules.transpeed-8k618-t-front-panel
      self.nixosModules.ir
      ../examples/transpeed-base.nix
      {
        nixelec.emmc.rootLabel = "nixelec-8k618";
        nixelec.macFromSid.enable = true;
        # IR : le DTS mainline de la carte active deja `ir@7040000` (verifie :
        # rc0 = sunxi-ir au boot), donc pas d'overlay. `remotes` vide = toutes
        # les tables du module ; deposer un .toml suffit a en ajouter une.
        nixelec.ir.enable = true;
      }
    ];
  };

  flake.nixosConfigurations.h96-max-h618-emmc = mkSystem {
    system = "aarch64-linux";
    modules = [
      self.nixosModules.h96-max-h618
      self.nixosModules.emmc-root
      self.nixosModules.mac-from-sid
      # Afficheur facade : profil de carte (fd6xx + module commun), importe
      # aussi par la composition HavenOS. Le contrat reste dans nixelec-common.
      self.nixosModules.h96-max-h618-front-panel
      self.nixosModules.ir
      ../examples/h96-max-base.nix
      {
        nixelec.emmc.rootLabel = "nixelec-h96";
        nixelec.macFromSid.enable = true;
        # IR : le DTS de carte laisse `ir@7040000` en `disabled` (verifie sur
        # le DTB deploye), contrairement a la Transpeed, d'ou l'overlay.
        # Le module le fournit en `.dtbo` deja compile : avec un `dtsFile`,
        # `compileDTS` de nixpkgs tire `kernel.dev` et fait recompiler le
        # noyau (mesure le 2026-11-16) ; en `.dtbo`, seuls dtc et fdtoverlay
        # tournent sur le DTB deja construit.
        nixelec.ir.enable = true;
        nixelec.ir.enableDeviceTree = true;
      }
    ];
  };

  # Pilote Ethernet vendor de la Transpeed, hors arbre. Construit contre le
  # noyau de la carte (qui porte les patches 0001-0004), donc hors du système :
  # le CI doit le construire et le pousser explicitement pour le cache.
  # `kernelModuleMakeFlags` vient de `linuxPackagesFor` (nixpkgs 26.11) : il
  # porte `cmd_sign=kmodigest`, les outils croisés absolus et `INSTALL_MOD_STRIP`.
  flake.packages.aarch64-linux.sunxi-gmac =
    let
      kp = self.nixosConfigurations.transpeed-8k618-t.config.boot.kernelPackages;
    in
    inputs.nixpkgs.legacyPackages.aarch64-linux.callPackage ../packages/sunxi-gmac {
      kernel = kp.kernel;
      kernelModuleMakeFlags = kp.kernelModuleMakeFlags or [ ];
    };

  # SPI fallback bootloader: U-Boot alone, written at SPI offset 0 (not 8 KiB,
  # which is the SD offset). The SPL header is eGON.BT0 and the U-Boot FIT
  # follows at 0xA000. `flash-spi-uboot` on the board backs up the SPI first.
  flake.packages.aarch64-linux.orangepizero3-spi-uboot =
    inputs.nixpkgs.legacyPackages.aarch64-linux.runCommand "orangepizero3-spi-uboot" { }
      ''
        mkdir -p $out
        cp ${self.nixosConfigurations.orangepizero3.config.hardware.nixbian.uBoot.package}/u-boot-sunxi-with-spl.bin $out/
        echo "Write this file to SPI offset 0 (not 8 KiB); see docs/deployment.md." > $out/README
      '';

  # Driver and kernel headers: kernel.dev is a build input, not part of the
  # system closure, so it must be built and pushed explicitly for the cache.
  flake.packages.aarch64-linux.uwe5622 =
    let
      kp = self.nixosConfigurations.orangepizero3-cache.config.boot.kernelPackages;
    in
    inputs.nixpkgs.legacyPackages.aarch64-linux.callPackage ../packages/uwe5622 {
      kernel = kp.kernel;
      kernelModuleMakeFlags = kp.kernelModuleMakeFlags or [ ];
    };

  flake.packages.aarch64-linux.kernel-dev =
    self.nixosConfigurations.orangepizero3-cache.config.boot.kernelPackages.kernel.dev;
}
