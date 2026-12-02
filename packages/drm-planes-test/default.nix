{
  lib,
  stdenv,
  libdrm,
  pkg-config,
}:

stdenv.mkDerivation {
  pname = "drm-planes-test";
  version = "0.1.0";

  src = ./.;

  dontConfigure = true;

  nativeBuildInputs = [ pkg-config ];
  buildInputs = [ libdrm ];

  buildPhase = ''
    runHook preBuild
    $CC -O2 -Wall -Wextra -o drm-planes-test main.c \
      $(pkg-config --cflags --libs libdrm)
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm755 drm-planes-test $out/bin/drm-planes-test
    runHook postInstall
  '';

  meta = {
    description = "Pose une mire NV12/P010 sur un plan DRM overlay avec mise à l'échelle (preuve du scaler DE33)";
    license = lib.licenses.mit;
    platforms = lib.platforms.linux;
  };
}
