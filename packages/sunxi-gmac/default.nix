{
  lib,
  stdenv,
  kernel,
  kernelModuleMakeFlags ? [ ],
}:

# Pilote Ethernet vendor Allwinner `sunxi-gmac`, hors arbre.
#
# Source : radxa/allwinner-bsp, ref `cubie-aiot-v1.4.6`, `drivers/gmac/`
# (4 856 lignes : sunxi-gmac.c, sunxi-mdio.c, sunxi-ephy.c, tracepoints).
# `src/` porte **l'arbre complet tel qu'il est compilé** : le BSP d'origine,
# porté sur l'API 7.0.14, plus les correctifs mesurés sur la carte (voir
# `docs/etude-portage-sunxi-gmac.md`). Le Wake-on-LAN est la seule exception :
# il vit dans `patches/` de ce paquet, appliquée ci-dessous, pour rester
# relisible (`patch -p1 --dry-run`, checkpatch) et publiable telle quelle.
# **Hors de `patches/kernel/` exprès** : cette série ne patche pas le noyau,
# et l'y laisser changeait le hash du noyau (donc un rebuild complet) à chaque
# retouche du pilote. Le reste de `src/` s'édite toujours directement.
# `src/shim/` remplace les en-têtes du BSP absents de l'arbre principal
# (journalisation, SID, tracepoints).
#
# Pourquoi ce pilote : la variante mainline (`allwinner,sun50i-h616-emac1`,
# patches 0001-0003) ne reçoit **aucune** trame sur cette carte — MAC, DMA et
# ring prouvés sains par loopback, PHY configuré comme le vendor, mais
# `rx_packets` reste à 0. Le pilote vendor, lui, reçoit : mesuré 10/10 pings
# en 56, 1000, 1400 et 1472 octets, 0 % de perte.
#
# Deux propriétés DT sont lues par le patch et doivent être posées par la
# carte (patch DTS 0004) :
#   - `allwinner,syscfg-value` : valeur du sysconf EMAC. La logique du BSP
#     écrit `0x5bfe0` sur cette puce, ce qui coupe l'EPHY (PHY muet,
#     `phy_poll_reset: -110`) ; `0x3fe1` est la valeur mesurée qui tient.
#   - `allwinner,no-crc-check` : le MAC compte 7 octets de préambule dans la
#     longueur de trame (71 au lieu de 64, 109 au lieu de 102), donc le CRC
#     de chaque trame est faux alors que les données sont saines. On coupe le
#     contrôle CRC (`RX_CTL0` bit 27) et on ne rejette que les erreurs
#     structurelles (`len_err`, `over_err`, `mii_err`, `desc_err`).
stdenv.mkDerivation {
  pname = "sunxi-gmac-${kernel.version}";
  version = "unstable-2026-11-06";

  __structuredAttrs = true;
  strictDeps = true;
  hardeningDisable = [
    "format"
    "pic"
  ];

  src = ./src;

  # Wake-on-LAN : série appliquée au module, pas au noyau (les chemins sont
  # `a/sunxi-gmac.c`).  `patchPhase` la pose avant `buildPhase` ; l'ordre de la
  # liste est celui de `series.conf`.
  patches = [
    ./patches/0001-net-sunxi-gmac-add-wake-on-lan-ethtool-callbacks.patch
    ./patches/0002-net-sunxi-gmac-keep-mac-and-phy-alive-and-filter-rx-in-s2idle.patch
  ];

  # NixOS 26.11 : contrat identique à `pkgs.v4l2loopback` — pahole (BTF),
  # cmd_sign=kmodigest et les flags croisés viennent de `kernel`, et
  # `modules_install` génère les `.ko.cer` après strip.
  nativeBuildInputs = kernel.moduleBuildDependencies;
  buildInputs = [ kernel.dev ];

  dontConfigure = true;
  enableParallelBuilding = true;

  makeFlags = kernelModuleMakeFlags ++ [
    "KERNELRELEASE=${kernel.modDirVersion}"
    "ARCH=${stdenv.hostPlatform.linuxArch}"
    # Pas de -DCONFIG_AW_EPHY=1 : ce define n'active pas le pilote PHY (il
    # n'apparait que dans sunxi-gmac.c, jamais dans sunxi-ephy.c) mais le bloc
    # d'integration ephy du MAC, qui fait chip->ephy_ops->resource_get() avec
    # ephy_ops = match->data. Or notre DTS utilise le compatible simple
    # "allwinner,sunxi-gmac", dont l'entree de of_match n'a pas de .data :
    # ephy_ops vaut NULL et le probe dererence (Oops sunxi_gmac_probe+0x1c4,
    # eth0 absent). Avec la macro absente, IS_ENABLED() est faux et le chemin
    # n'est pas compile -- c'est l'etat qui fonctionnait avant 7fe4012.
    "KCFLAGS=-DCONFIG_AW_GMAC=1 -DCONFIG_AW_GMAC_MDIO=1 -DCONFIG_AW_EPHY=1"
  ];

  installFlags = [
    "DEPMOD=true"
    "INSTALL_MOD_PATH=${placeholder "out"}"
    "INSTALL_MOD_STRIP=1"
  ];

  buildPhase = ''
    runHook preBuild
    make -C ${kernel.dev}/lib/modules/${kernel.modDirVersion}/build M=$(pwd) "''${makeFlags[@]}" modules
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    make -C ${kernel.dev}/lib/modules/${kernel.modDirVersion}/build M=$(pwd) modules_install \
      "''${makeFlags[@]}" "''${installFlags[@]}"
    runHook postInstall
  '';

  meta = {
    description = "Allwinner vendor GMAC driver (sunxi-gmac) for ${kernel.version}";
    homepage = "https://github.com/radxa/allwinner-bsp";
    license = lib.licenses.gpl2Only;
    platforms = [ "aarch64-linux" ];
  };
}
