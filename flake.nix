{
  description = "nixelec-sunxi64 — reusable NixOS appliance for Allwinner H616/H618 (Orange Pi Zero 3)";

  inputs = {
    nixpkgs.url = "github:NixOS/nixpkgs/cd4ea8d57de16f4810bc5f14207bac45fbf19f67";

    flake-parts.url = "github:hercules-ci/flake-parts";

    nixbian = {
      # Spike 7.3 : la branche nixbian porte la plateforme sunxi64-edge sur
      # linux-7.3.6 (Armbian v26.11.0-trunk.140). À remettre sur
      # `github:zibaone/nixbian` (master) avant tout merge.
      url = "github:zibaone/nixbian/spike/h618-7.3-4k";
      inputs.nixpkgs.follows = "nixpkgs";
    };

    # Contrats de service matériel-agnostiques (wifi-client, ir, front-panel,
    # emmc-root, overlay DT). La couche carte apporte les pilotes et les données.
    nixelec-common = {
      url = "github:zibaone/nixelec-common";
      inputs.nixpkgs.follows = "nixpkgs";
      inputs.flake-parts.follows = "flake-parts";
    };

    # Kodi + FFmpeg avec la demande V4L2 étatique. Le banc 4K en a besoin :
    # `nixelec-sunxi64` ne porte pas le lecteur (il vit dans `nixelec-kiosk`
    # côté flotte), mais une mesure d'affichage sans Kodi n'a pas de sens.
    # La branche est celle du backport AFBC ; son nixpkgs est déjà notre pin,
    # donc le Kodi construit ici est exactement celui du cache.
    v4l2request = {
      # 0015 : ne plus epinger le buffer DRMPRIME affiche. Sinon
      # CRendererDRMPRIME::NeedBuffer garde un slot du pool de 6 et
      # OutputPicture paie un timeout de 50 ms par image (~15 fps mesure).
      # Bump permanent, CI 49244932378 verte.
      url = "github:zibaone/nix-v4l2-request/fe874f00abed099a64bd6d55b5d74a61e32542cd";
      inputs.nixpkgs.follows = "nixpkgs";
    };
  };

  outputs =
    inputs@{ flake-parts, ... }:
    flake-parts.lib.mkFlake { inherit inputs; } {
      systems = [
        "x86_64-linux"
        "aarch64-linux"
      ];

      imports = [
        ./parts/modules.nix
        ./parts/configurations.nix
        ./parts/packages.nix
        ./parts/checks.nix
      ];
    };
}
