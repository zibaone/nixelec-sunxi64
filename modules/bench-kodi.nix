# Kiosque de banc : Kodi sur tty1, en session logind, avec le média de mesure
# dans la fermeture.
#
# Ce n'est pas le kiosque de production — celui-là vit dans `nixelec-kiosk` et
# n'a rien à faire ici. C'est l'outil qui rend une mesure d'affichage
# reproductible : même noyau, même Kodi, même fichier, même environnement à
# chaque démarrage, sans rien taper sur la carte.
#
# Pourquoi une unité et pas un `kodi` lancé à la main : la maîtrise DRM. Un
# processus lancé depuis un shell SSH n'appartient à aucun siège logind ; la
# console framebuffer garde alors le CRTC, `drmSetMaster` répond EBUSY, Kodi se
# rabat sur le rendu GL et aucun plan vidéo n'est jamais utilisé. `PAMName=login`
# place Kodi dans une vraie session, ce qui lui donne le siège et donc la carte.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixelec.benchKodi;

  # Mires SMPTE 4K50 10 bits, 400 images : le fichier qui a servi aux mesures
  # AFBC/P010. Construit à la compilation, donc identique d'un démarrage à
  # l'autre — une mesure ne dépend pas de ce qu'on a pensé à copier.
  media =
    pkgs.runCommand "bench-4k50-main10.mkv"
      {
        nativeBuildInputs = [ pkgs.ffmpeg ];
      }
      ''
        ffmpeg -y -hide_banner -loglevel error \
          -f lavfi -i "smptehdbars=size=3840x2160:rate=50:duration=8" \
          -pix_fmt yuv420p10le -c:v libx265 -preset ultrafast \
          -x265-params "log-level=error:keyint=50:bframes=0" -tag:v hvc1 "$out"
      '';

  # Échantillonne l'état des plans DRM pendant la lecture. Les 8 s de média
  # passent vite : sans ça, la question « le plan vidéo a-t-il porté une image »
  # se répond à l'œil, et ce n'est pas une mesure.
  probe = pkgs.writeShellScript "bench-planes-probe" ''
    out=/run/bench-planes.log
    : > "$out"
    i=0
    while [ "$i" -lt 600 ]; do
      for p in 35 41 45 50 56 62; do
        st=$(sed -n "/^plane\[$p\]/,/rotation/p" /sys/kernel/debug/dri/0/state 2>/dev/null \
             | grep -E 'crtc=|fb=' | tr '\n' ' ' | tr '\t' ' ')
        echo "$p $st" >> "$out"
      done
      sleep 0.2
      i=$((i + 1))
    done
  '';
in
{
  options.nixelec.benchKodi = {
    enable = lib.mkEnableOption "kiosque de mesure Kodi sur tty1";

    package = lib.mkOption {
      type = lib.types.package;
      default = pkgs.kodi;
      description = "Kodi à lancer (par défaut celui du pin nixpkgs, sans les patchs V4L2).";
    };

    afbc = lib.mkOption {
      type = lib.types.bool;
      default = false;
      description = ''
        Passe `V4L2_REQUEST_AFBC=1` au décodeur. À laisser à `false` tant que le
        décompresseur AFBC du plan n'est pas implémenté côté DRM : le décodage
        est plus rapide, mais l'écran est noir.
      '';
    };
  };

  config = lib.mkIf cfg.enable {
    # Sans ce groupe, l'unité meurt sur `Failed to determine credentials for
    # group 'kodi'` (status=216/GROUP) : `isNormalUser` ne crée pas de groupe
    # homonyme.
    users.groups.kodi = { };

    users.users.kodi = {
      isNormalUser = true;
      home = "/var/lib/kodi";
      group = "kodi";
      extraGroups = [
        "video"
        "audio"
        "input"
        "render"
      ];
    };

    # Le profil Kodi contient kodi.log et les bases ; il doit appartenir à
    # l'utilisateur qui lance le lecteur, sinon Kodi sort sans rien écrire.
    systemd.tmpfiles.rules = [
      "d /var/lib/kodi 0700 kodi kodi -"
      "d /var/lib/kodi/.kodi 0700 kodi kodi -"
    ];

    systemd.services.kodi = {
      description = "Kodi (banc de mesure 4K)";
      wantedBy = [ "multi-user.target" ];
      conflicts = [ "getty@tty1.service" ];
      after = [ "systemd-user-sessions.service" ];
      environment = {
        HOME = "/var/lib/kodi";
        KODI_HOME = "/var/lib/kodi";
        XDG_RUNTIME_DIR = "/run/kodi";
        # Les wrappers de Kodi appellent `date`, `id` et `tr` : sans PATH, ils
        # échouent en boucle (« command not found ») avant d'atteindre Kodi.
        PATH = lib.mkForce "/run/current-system/sw/bin:/run/wrappers/bin";
        V4L2_REQUEST_AFBC = if cfg.afbc then "1" else "0";
      };
      serviceConfig = {
        User = "kodi";
        Group = "kodi";
        RuntimeDirectory = "kodi";
        RuntimeDirectoryMode = "0700";
        # `kodi --standalone` plutôt que `kodi-standalone` : le wrapper gère un
        # VT et relance en boucle, et il est le premier à casser quand
        # l'environnement est minimal.
        #
        # Mesuré le 2026-12-02 : ce build ignore l'argument fichier (aucune
        # ligne « Opening stream »), et son serveur JSON-RPC ne démarre pas
        # malgré `services.webserver` à true. La lecture reste donc à
        # déclencher autrement — voir docs/backlog #70.
        ExecStart = "${cfg.package}/bin/kodi --standalone ${media}";
        Restart = "no";
      };
    };

    systemd.services.bench-planes = {
      description = "Échantillonne les plans DRM pendant la lecture";
      wantedBy = [ "multi-user.target" ];
      before = [ "kodi.service" ];
      serviceConfig = {
        Type = "simple";
        ExecStart = probe;
        Restart = "no";
      };
    };
  };
}
