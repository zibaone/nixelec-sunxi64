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
      # 0016 : pool de rendu passe de 6 a 12 buffers pour absorber l'ecart
      # entre decodeur et presentation. CI 49264042950 verte.
      url = "github:zibaone/nix-v4l2-request/52e38887ef7c83d07e8c7510024fe68a8e3b95d7";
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
