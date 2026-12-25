#!/usr/bin/env python3
"""Applique à une copie locale du nixbian public les deux correctifs 26.11 :
journald.settings.Journal et kernelTarget (stdenv.hostPlatform.linux-kernel retiré).
"""
import sys
from pathlib import Path

root = Path(sys.argv[1])

p = root / "nix/parts/nixos-module.nix"
s = p.read_text()
old = '''    services.journald.extraConfig = lib.mkIf cfg.sdCard.wearMitigation.enable (
      lib.mkDefault "Storage=volatile"
    );'''
new = '''    services.journald.settings.Journal.Storage = lib.mkIf cfg.sdCard.wearMitigation.enable (
      lib.mkDefault "volatile"
    );'''
assert old in s, "journald pattern missing"
p.write_text(s.replace(old, new, 1))

for rel in ("metadata/nix/library.nix", "src/armbian_extractor/templates/library.nix"):
    p = root / rel
    s = p.read_text()
    old1 = "        karch = pkgs.stdenv.hostPlatform.linuxArch;\n"
    new1 = old1 + '''        # Nixpkgs 26.11 a supprime `stdenv.hostPlatform.linux-kernel`.
        kernelTarget =
          pkgs.stdenv.hostPlatform.linux-kernel.target or (
            if pkgs.stdenv.hostPlatform.isx86 then
              "bzImage"
            else if pkgs.stdenv.hostPlatform.isAarch32 then
              "zImage"
            else if pkgs.stdenv.hostPlatform.isAarch64 || pkgs.stdenv.hostPlatform.isRiscV then
              "Image"
            else if pkgs.stdenv.hostPlatform.isLoongArch64 then
              "vmlinuz.efi"
            else
              "vmlinux"
          );
'''
    assert old1 in s, f"karch missing in {rel}"
    s = s.replace(old1, new1, 1)
    assert "inherit (pkgs.stdenv.hostPlatform.linux-kernel) target;" in s, rel
    s = s.replace("inherit (pkgs.stdenv.hostPlatform.linux-kernel) target;", "target = kernelTarget;")
    p.write_text(s)

print("shim nixbian 26.11 pret")
