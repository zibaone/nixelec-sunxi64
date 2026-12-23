# Kiosque de banc : Kodi sur tty1, dans une session logind, avec le média de
# mesure dans la fermeture.
#
# Ce n'est pas le kiosque de production — celui-là vit dans `nixelec-kiosk`.
# Mais il en copie l'unité et la recette de réglages, parce que ce sont elles
# qui marchent sur les cartes : `PAMName=login` + `TTYPath=/dev/tty1` placent
# Kodi dans une vraie session, ce qui lui donne le siège logind et donc la
# maîtrise DRM. Sans ça `CWinSystemGbm::InitWindowSystem` échoue (`failed to
# initialize Atomic DRM`), Kodi abandonne son initialisation, et l'on n'a ni
# plan vidéo, ni serveur web, ni lecture — trois symptômes pour une cause.
#
# Les réglages sont posés par xmlstarlet comme dans `kodi-settings` : valeur
# explicite et suppression de `default="true"`, sinon Kodi ignore le texte et
# reprend sa valeur compilée. Le serveur web exige un mot de passe non vide.
{
  config,
  lib,
  pkgs,
  ...
}:

let
  cfg = config.nixelec.benchKodi;

  # Le Kodi de ce flake n'est pas compile avec HAS_ZEROCONF (pas de
  # libavahi-client dans la closure) : `services.zeroconf=true` ne publie
  # donc rien toute seule. On annonce les memes enregistrements qu'amont
  # avec avahi-publish-service, pour que Yatse voie le banc sans saisie
  # manuelle. Le UUID relu du profil garde l'annonce coherente avec Kodi.
  publishKodi = pkgs.writeShellScript "publish-kodi-service" ''
    set -eu
    settings=/var/lib/kodi/.kodi/userdata/guisettings.xml
    uuid=$(${pkgs.xmlstarlet}/bin/xmlstarlet sel -t \
      -v "//setting[@id='services.deviceuuid']" "$settings" 2>/dev/null || true)
    uuid=''${uuid:-00000000-0000-0000-0000-000000000000}
    exec ${pkgs.avahi}/bin/avahi-publish-service \
      "$1" "$2" "$3" "txtvers=1" "uuid=$uuid"
  '';

  # Mires SMPTE 4K50 10 bits, 400 images. Construit à la compilation, donc
  # identique d'un démarrage à l'autre — une mesure ne dépend pas de ce qu'on
  # a pensé à copier sur la carte.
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

  # Ne jamais fabriquer un guisettings minimal : mesuré le 2026-12-02, Kodi
  # segfaulte dessus (`CAdvancedSettings::OnSettingsLoaded` → `GetBool` sur un
  # réglage absent, status=139). On ne patche donc qu'un fichier que Kodi a
  # lui-même écrit ; au tout premier démarrage on ne fait rien, le fichier
  # apparaît, et le boot suivant applique les réglages.
  applySettings = pkgs.writeShellScript "bench-kodi-settings" ''
    set -eu
    settings=/var/lib/kodi/.kodi/userdata/guisettings.xml
    ${pkgs.coreutils}/bin/install -d -o kodi -g users -m 0700 "$(dirname "$settings")"
    if [ ! -s "$settings" ]; then
      echo "guisettings.xml absent : réglages appliqués au prochain démarrage" >&2
      exit 0
    fi
    ${pkgs.xmlstarlet}/bin/xmlstarlet ed -L \
      -u "//setting[@id='services.webserver']" -v true \
      -u "//setting[@id='services.esallinterfaces']" -v true \
      -u "//setting[@id='services.webserverauthentication']" -v true \
      -u "//setting[@id='services.webserverusername']" -v "kodi" \
      -u "//setting[@id='services.webserverpassword']" -v "${cfg.webServerPassword}" \
      -u "//setting[@id='services.webserverport']" -v "8080" \
      -u "//setting[@id='services.webserverssl']" -v false \
      -u "//setting[@id='services.zeroconf']" -v true \
      -u "//setting[@id='services.devicename']" -v "zero3-banc" \
      -u "//setting[@id='debug.showloginfo']" -v false \
      -u "//setting[@id='audiooutput.guisoundmode']" -v 0 \
      -u "//setting[@id='audiooutput.audiodevice']" -v "ALSA:sysdefault:CARD=HDMI" \
      -u "//setting[@id='lookandfeel.soundskin']" -v "" \
      -d "//setting[@id='services.webserver']/@default" \
      -d "//setting[@id='services.esallinterfaces']/@default" \
      -d "//setting[@id='services.webserverpassword']/@default" \
      -d "//setting[@id='services.devicename']/@default" \
      -d "//setting[@id='audiooutput.guisoundmode']/@default" \
      -d "//setting[@id='audiooutput.audiodevice']/@default" \
      -d "//setting[@id='lookandfeel.soundskin']/@default" \
      "$settings"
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
        st=$(${pkgs.gnused}/bin/sed -n "/^plane\[$p\]/,/rotation/p" /sys/kernel/debug/dri/0/state 2>/dev/null \
             | ${pkgs.gnugrep}/bin/grep -E 'crtc=|fb=' | ${pkgs.coreutils}/bin/tr '\n' ' ' | ${pkgs.coreutils}/bin/tr '\t' ' ')
        echo "$p $st" >> "$out"
      done
      ${pkgs.coreutils}/bin/sleep 0.2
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

    webServerPassword = lib.mkOption {
      type = lib.types.str;
      default = "bench";
      description = ''
        Mot de passe du serveur JSON-RPC (utilisateur `kodi`). Non vide par
        obligation : Kodi ne démarre pas son serveur web sans lui, et le kiosque
        désactive explicitement le service dans ce cas.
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

    # Yatse découvre Kodi par deux canaux : le serveur web HTTP 8080 et
    # l'EventServer UDP 9777. Le Zeroconf de Kodi est un client Avahi : sans
    # démon, `services.zeroconf=true` dans guisettings ne publie rien. Le nom
    # par défaut « Kodi » est identique sur toutes les cartes, donc on donne
    # un nom distinct au banc. mDNS sort en UDP/5353.
    services.avahi.enable = true;
    services.avahi.publish.enable = true;
    services.avahi.publish.userServices = true;
    networking.firewall.allowedTCPPorts = [
      8080
      9090
    ];
    networking.firewall.allowedUDPPorts = [
      5353
      9777
    ];

    systemd.services.avahi-publish-kodi-jsonrpc = {
      description = "Announce Kodi JSON-RPC TCP pour Yatse";
      after = [
        "avahi-daemon.service"
        "kodi.service"
      ];
      wants = [
        "avahi-daemon.service"
        "kodi.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Restart = "always";
        RestartSec = 5;
        ExecStart = "${publishKodi} \"zero3-banc jsonrpc-tcp\" _xbmc-jsonrpc._tcp 9090";
      };
    };

    systemd.services.avahi-publish-kodi-http = {
      description = "Announce Kodi JSON-RPC HTTP pour Yatse";
      after = [
        "avahi-daemon.service"
        "kodi.service"
      ];
      wants = [
        "avahi-daemon.service"
        "kodi.service"
      ];
      wantedBy = [ "multi-user.target" ];
      serviceConfig = {
        Restart = "always";
        RestartSec = 5;
        ExecStart = "${publishKodi} \"zero3-banc jsonrpc-http\" _xbmc-jsonrpc-h._tcp 8080";
      };
    };

    # Le profil Kodi contient kodi.log et les bases ; il doit appartenir à
    # l'utilisateur qui lance le lecteur, sinon Kodi sort sans rien écrire.
    systemd.tmpfiles.rules = [
      "d /var/lib/kodi 0700 kodi users -"
      "d /var/lib/kodi/.kodi 0700 kodi users -"
    ];

    systemd.services.bench-kodi-settings = {
      description = "Réglages Kodi du banc (serveur web, sons d'interface)";
      requiredBy = [ "kodi.service" ];
      before = [ "kodi.service" ];
      serviceConfig = {
        Type = "oneshot";
        ExecStart = applySettings;
      };
    };

    systemd.services.kodi = {
      description = "Kodi (banc de mesure 4K)";
      wantedBy = [ "multi-user.target" ];
      after = [
        "systemd-user-sessions.service"
        "bench-kodi-settings.service"
      ];
      requires = [ "bench-kodi-settings.service" ];
      conflicts = [ "getty@tty1.service" ];
      restartIfChanged = false;
      environment = {
        HOME = "/var/lib/kodi";
        # KODI_HOME ne doit PAS être posé : cette variable désigne la racine
        # d'installation de Kodi (celle qui contient `system/settings/`). La
        # pointer sur le profil utilisateur vide le registre de réglages, et
        # `CAdvancedSettings::OnSettingsLoaded` déréférence alors un nul :
        # SIGSEGV en 2,7 s, mesuré le 2026-12-02. C'était la cause des trois
        # symptômes (pas de web, pas d'ES, pas de lecture), pas le mot de passe.
        XDG_RUNTIME_DIR = "/run/kodi";
        # Kodi rend en GBM : sans cette variable, son initialisation reste
        # bloquée en attente d'un fence DRM (`drm_syncobj_wait_ioctl`), le
        # thread principal passe en D et aucun service ne démarre — ni 8080,
        # ni 9777. Mesuré le 2026-12-02 ; le contournement est celui du
        # kiosque (`disableAsyncFence`), pas une invention du banc.
        # Desactive pour le test de course decodeur/affichage (2026-12-03) :
        # le contournement supprime l attente de fence avant liberation du
        # buffer, ce qui laisse le decodeur reecrire une image encore balayee.
        #
        # Reactive le 2026-12-06, la course etant couverte autrement : le patch
        # Kodi 0011 attend desormais la fence de sortie du flip avant de rendre
        # le tampon (WaitFlipDone). Mesure du jour : sans cette variable, le
        # plan d interface porte une fence sans framebuffer (WARN_ON dans
        # drm_atomic_helper_wait_for_fences, ligne 1854) ; ce commit ne se
        # termine jamais, le CRTC reste « busy with a previous commit » et plus
        # rien ne s affiche jusqu au reboot. Avec la variable : zero echec de
        # commit sur une campagne de lecture complete.
        KODI_GBM_DISABLE_ASYNC_FENCE = "1";
        V4L2_REQUEST_AFBC = if cfg.afbc then "1" else "0";
        PATH = lib.mkForce "/run/current-system/sw/bin:/run/wrappers/bin";
      };
      serviceConfig = {
        User = "kodi";
        Group = "users";
        # Kodi réécrit guisettings.xml par renommage d'un fichier temporaire :
        # le mode du nouveau fichier vient de l'umask, pas de l'ancien (mesure
        # du kiosque, 600 → 644 en 5 s sans cette ligne).
        UMask = "0077";
        # XDG_RUNTIME_DIR=/run/kodi (posé plus haut) doit exister et
        # appartenir à kodi, sinon EGL/GBM n'ont pas de répertoire de
        # session à eux.
        RuntimeDirectory = "kodi";
        RuntimeDirectoryMode = "0700";
        # Le siège logind, et donc la maîtrise DRM.
        PAMName = "login";
        TTYPath = "/dev/tty1";
        TTYReset = "yes";
        TTYVHangup = "yes";
        StandardInput = "tty";
        StandardOutput = "journal";
        StandardError = "journal";
        ExecStart = "${cfg.package}/bin/kodi --standalone --windowing=gbm ${media}";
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
