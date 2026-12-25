# Compatibilité NixOS 26.11 sur la branche spike de préchauffage CI.
# Le module nixbian public épinglé pose encore `services.journald.extraConfig`,
# option retirée en 26.11 (assertion « no longer has any effect »).
# Désactiver wearMitigation supprime cette définition sans toucher à l'épingle
# nixbian : seuls journald/tmpfs/zram changent, le noyau et les pilotes non.
{ lib, ... }:
{
  hardware.nixbian.sdCard.wearMitigation.enable = lib.mkForce false;
}
