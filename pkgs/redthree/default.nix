# Red Three, TypingTurtle's static recompilation of Rogue Squadron III: Rebel
# Strike (a fork of Red Two), on aurora like Dusklight. The release AppImage,
# patched onto nixpkgs: a source build translates the player's own disc into
# C++ at build time, which a Nix build cannot have.
#
# It ships the game's code in recompiled form and none of its data: every
# asset is read from the player's disc, given with --disc at launch.
{
  lib,
  stdenv,
  fetchurl,
  appimageTools,
  autoPatchelfHook,
  makeWrapper,
  libpng,
  zlib,
  freetype,
  vulkan-loader,
  libglvnd,
  libxkbcommon,
  wayland,
  libdecor,
  libx11,
  libxext,
  libxrandr,
  libxcursor,
  libxi,
  libxfixes,
  libxscrnsaver,
  libxtst,
  alsa-lib,
  libpulseaudio,
  pipewire,
  udev,
  dbus,
  libdrm,
}:
let
  pname = "redthree";
  version = "0.3.2";
  src = fetchurl {
    url = "https://github.com/TypingTurtle/red_three/releases/download/v${version}/RedThree-x86_64.AppImage";
    hash = "sha256-dSf9em3KpDTA4jHHGfHAFcM1J8Nc7Dm++bOM+Yd0AH8=";
  };
  extracted = appimageTools.extract { inherit pname version src; };
  # SDL and Dawn dlopen these. libcurl is left out on purpose: it is the
  # update check's and RetroAchievements' only way onto the network.
  dlopened = [
    vulkan-loader
    libglvnd
    libxkbcommon
    wayland
    libdecor
    libx11
    libxext
    libxrandr
    libxcursor
    libxi
    libxfixes
    libxscrnsaver
    libxtst
    alsa-lib
    libpulseaudio
    pipewire
    udev
    dbus
    libdrm
  ];
in
stdenv.mkDerivation {
  inherit pname version;
  src = extracted;

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    libpng
    zlib
    freetype
    stdenv.cc.cc.lib
  ]
  ++ dlopened;

  autoPatchelfIgnoreMissingDeps = [
    "libsteam_api.so"
    "libGLES_CM.so.1"
  ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    # The pipeline cache sits beside the binary and the font in ../share/red-two.
    mkdir -p $out/share/redthree
    cp -r usr/bin usr/share $out/share/redthree/
    chmod +x $out/share/redthree/bin/red_three
    makeWrapper $out/share/redthree/bin/red_three $out/bin/red_three \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath dlopened}
    runHook postInstall
  '';

  meta = {
    description = "Native static recompilation of Star Wars Rogue Squadron III: Rebel Strike (GameCube, USA)";
    homepage = "https://github.com/TypingTurtle/red_three";
    # MIT for the recompiler and runtime; the binary holds the game's code, recompiled.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "red_three";
  };
}
