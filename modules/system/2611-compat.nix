# Compatibilité NixOS 26.11 sur la branche spike de préchauffage CI.
# Le module nixbian public épinglé pose encore `services.journald.extraConfig`,
# option retirée en 26.11 (assertion « no longer has any effect »).
# Désactiver wearMitigation supprime cette définition sans toucher à l'épingle
# nixbian : seuls journald/tmpfs/zram changent, le noyau et les pilotes non.
#
# Contrat kmodigest 26.11 de `system.modulesTree` : le pruner de l'épingle
# (`nixbian@1f3dcbd`) copie `modules.order` entier et ne transmet pas
# `modules.cer`, alors que `kernel/build.nix:543-548` remplace les `.ko.cer`
# individuels par un `modules.cer` concaténé et que `kmod/aggregator.nix:40-49`
# l'exige dans le premier arbre de `system.modulesTree`. On enveloppe donc
# l'arbre pruné pour filtrer `modules.order` et `modules.cer` sur les modules
# internes retenus, uniquement sous 26.11 (parité drvPath 26.05 préservée).
{
  lib,
  pkgs,
  config,
  nixbian,
  ...
}:
let
  isNixos2611 = lib.versionAtLeast (pkgs.lib.trivial.release or "0") "26.11";
  cfg = config.hardware.nixbian;
  armbianLib = nixbian.lib.loadMetadata pkgs (nixbian.outPath + "/metadata");
  boardKey = "${cfg.board}-${cfg.kernelVendor}";
  boardData = armbianLib.platforms.${boardKey} or null;
  helpers = import (nixbian.outPath + "/metadata/nix/library.nix") { inherit pkgs; };
  kernel = config.boot.kernelPackages.kernel;
  usePruned =
    cfg.enable && cfg.kernelModules.prune && !cfg.kernelModules.full && (boardData.dtb or null) != null;
  withModulesCer =
    pruned:
    pkgs.runCommand "${pruned.name}-cer" { nativeBuildInputs = [ pkgs.python3 ]; } ''
      cp -a ${pruned}/. $out/
      chmod -R u+w "$out"
      python3 ${./2611-modules-cer.py} --pruned "$out" --full ${kernel.modules}
    '';
  prunedTree =
    if usePruned then
      [
        (withModulesCer (
          helpers.pruneKernelModules {
            name = "linux-modules-${boardKey}-pruned";
            kernelOut = kernel;
            modules = kernel.modules;
            dtb = "${kernel}/dtbs/${boardData.dtb}";
            extraKeep = cfg.kernelModules.extraKeep ++ config.boot.kernelModules;
            extraKeepPaths = config.boot.extraModulePackages;
          }
        ))
      ]
    else
      [ kernel.modules ];
in
{
  hardware.nixbian.sdCard.wearMitigation.enable = lib.mkForce false;
  # `mkOverride 49` bat le `mkForce` (50) de nixbian sur la même option ;
  # un second `mkForce` (50) concatènerait les deux listes de modules.
  system.modulesTree = lib.mkIf isNixos2611 (
    lib.mkOverride 49 (prunedTree ++ config.boot.extraModulePackages)
  );
}
