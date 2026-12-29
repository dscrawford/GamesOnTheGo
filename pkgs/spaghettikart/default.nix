# SpaghettiKart -- Harbour Masters' Mario Kart 64 port, on the mk64
# decompilation and libultraship. nixpkgs has it (1.0.0, from source), but
# that fetch is a deep git clone of every submodule and, being unfree, no
# cache holds it; upstream's Linux release is one AppImage, patched here the
# way pkgs/paperboat is.
#
# The binary links SDL2 statically but builds it with SDL's dynamic API, so
# SDL_DYNAMIC_API swaps in ours: the pads seen through the same SDL as every
# other game here, and SDL's own X11/Wayland/audio dlopens resolved by it.
#
# Read-only files (spaghetti.o2r, config.yml, yamls/, meta/) are found beside
# /proc/self/exe; mk64.o2r, saves and spaghettify.cfg.json go to $SHIP_HOME.
# It ships no game assets: mk64.o2r is made from the player's ROM by
# pkgs/spaghettikart-torch. See src/client/env/games/n64/usa.mario_kart_64.nix.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  unzip,
  SDL2,
  libglvnd,
  libGL,
}:
let
  pname = "spaghettikart";
  version = "1.0.0";
  zip = fetchurl {
    url = "https://github.com/HarbourMasters/SpaghettiKart/releases/download/${version}/spaghetti-linux.zip";
    hash = "sha256-VOJJvUqnHlXGMjnJwcDrUisHSX2F8u3hk5BwWeTeJQw=";
  };
  # config.yml reads its enums from this header, which the release leaves out;
  # Torch stops on "Failed to open header files for enums node" without it.
  defines = fetchurl {
    url = "https://raw.githubusercontent.com/HarbourMasters/SpaghettiKart/${version}/include/defines.h";
    hash = "sha256-qL5PWIMI28PsojWJpYCaC71cIytlQrr5yG3PGIpXPHQ=";
  };
  unpacked = stdenv.mkDerivation {
    name = "${pname}-${version}-zip";
    src = zip;
    nativeBuildInputs = [ unzip ];
    sourceRoot = ".";
    installPhase = "mkdir -p $out && cp spaghetti.appimage gamecontrollerdb.txt $out/";
  };
  extracted = appimageTools.extract {
    inherit pname version;
    src = "${unpacked}/spaghetti.appimage";
  };
in
stdenv.mkDerivation {
  inherit pname version;
  src = extracted;

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  # libOpenGL and the C++ runtime are all it names; the rest is SDL's, ours below.
  buildInputs = [
    stdenv.cc.cc.lib
    libglvnd
    libGL
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    share=$out/share/spaghettikart
    mkdir -p $share
    # usr/bin/lib and include are tinyxml2's build leftovers.
    cp -r usr/bin/Spaghettify usr/bin/spaghetti.o2r usr/bin/config.yml usr/bin/yamls usr/bin/meta $share/
    cp ${unpacked}/gamecontrollerdb.txt $share/
    install -Dm644 ${defines} $share/include/defines.h
    chmod +x $share/Spaghettify

    makeWrapper $share/Spaghettify $out/bin/Spaghettify \
      --set SDL_DYNAMIC_API ${lib.getLib SDL2}/lib/libSDL2-2.0.so.0 \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ libglvnd ]}
    runHook postInstall
  '';

  meta = {
    description = "PC port of Mario Kart 64 on the mk64 decompilation and libultraship";
    homepage = "https://github.com/HarbourMasters/SpaghettiKart";
    license = lib.licenses.unfree; # decompiled game code; ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "Spaghettify";
  };
}
