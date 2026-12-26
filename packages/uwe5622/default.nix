{
  lib,
  stdenv,
  fetchFromGitHub,
  kernel,
  kernelModuleMakeFlags ? [ ],
}:

# Out-of-tree WiFi/BT driver for the Unisoc UWE5622 (AW859A) combo found on
# the Orange Pi Zero 3 (SDIO, chipid 0x2355b001 = MARLIN3L_AB).
#
# Source: armbian/uwe5622, Allwinner branch (CONFIG_AW_WIFI_DEVICE_UWE5622).
# The tty-sdio Bluetooth module is not built: its Makefile does not include
# marlin_platform.h in out-of-tree builds, and it is not needed here.
#
# NixOS 26.11 : on reprend le contrat de `pkgs.v4l2loopback` (nixpkgs
# common-flags.nix:28-33, build.nix:156-169) — `kernel.moduleBuildDependencies`
# fournit pahole (BTF), `kernelModuleMakeFlags` fournit `cmd_sign=kmodigest`
# et les outils croisés absolus, et `modules_install` produit les `.ko.cer`
# après stripping que `kmod/aggregator.nix:40-49` ajoute à `modules.cer`.
stdenv.mkDerivation {
  pname = "uwe5622-${kernel.version}";
  version = "unstable-2026-10-13";

  __structuredAttrs = true;
  strictDeps = true;
  hardeningDisable = [
    "format"
    "pic"
  ];

  src = fetchFromGitHub {
    owner = "armbian";
    repo = "uwe5622";
    rev = "fa9d1a6703a93a85bcf68e865ebc2726474076ad";
    sha256 = "1w440plnhdmwg202bknfjdhmr1nmxblhgy5v9837aalg98xzbfwi";
  };

  nativeBuildInputs = kernel.moduleBuildDependencies;
  buildInputs = [ kernel.dev ];

  dontConfigure = true;
  enableParallelBuilding = true;

  makeFlags = kernelModuleMakeFlags ++ [
    "KERNELRELEASE=${kernel.modDirVersion}"
    "ARCH=${stdenv.hostPlatform.linuxArch}"
    "CONFIG_AW_WIFI_DEVICE_UWE5622=y"
    "CONFIG_WLAN_UWE5622=m"
    "UNISOC_FW_PATH_CONFIG=/etc/uwe5622/"
    "UNISOC_WIFI_CUS_CONFIG=/etc/uwe5622/"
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
    description = "Unisoc UWE5622 (AW859A) WiFi driver for ${kernel.version}";
    homepage = "https://github.com/armbian/uwe5622";
    license = lib.licenses.gpl2Only;
    platforms = [ "aarch64-linux" ];
  };
}
