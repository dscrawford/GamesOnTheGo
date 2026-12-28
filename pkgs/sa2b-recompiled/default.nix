# Sonic Adventure 2 Battle: Recompiled, a static recompilation of the
# GameCube game (USA, GSNE8P) on aurora. Upstream's Linux tarball patched onto
# nixpkgs like pkgs/melee-pc; its source at the tag builds only for Windows.
#
# It ships no game code: the launcher recompiles the player's disc to C++ and
# builds sa2b_game.so with the bundled clang and lld, beside the runtime that
# loads it. So the runtime runs from a copy in the game's state, and bin/sa2b
# starts the copy SA2B_DIR names.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  zlib,
  zstd,
  libpng,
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
  udev,
  libusb1,
  dbus,
  libdrm,
  libgbm,
  pipewire,
  fribidi,
  libthai,
}:
let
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
    udev
    libusb1
    dbus
    libdrm
    libgbm
    pipewire
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "sa2b-recompiled";
  version = "1.1.0";

  src = fetchurl {
    url =
      "https://github.com/sonsegajp/Sonic-Adventure-2-Battle-Recompiled/releases/download/"
      + "v${finalAttrs.version}/SA2BRecompiled-${finalAttrs.version}-linux-x64.tar.gz";
    hash = "sha256-U3DV6cBrsTuo/prylCtsRBsSsBMUKF/w4p0QQ3QAewA=";
  };

  nativeBuildInputs = [ autoPatchelfHook ];
  buildInputs = [
    zlib
    zstd
    libpng
    freetype
    fribidi
    libthai
    stdenv.cc.cc.lib
  ]
  ++ dlopened;
  # Optional SDL backends: GLES 1, Steam storage, JACK, the tray icon.
  autoPatchelfIgnoreMissingDeps = [
    "libGLES_CM.so.1"
    "libGLESv1_CM.so.1"
    "libsteam_api.so"
    "libjack.so.0"
    "libappindicator3.so.1"
    "libayatana-appindicator3.so.1"
    "libgtk-3.so.0"
    "libgdk-3.so.0"
  ];

  dontConfigure = true;
  dontBuild = true;

  # tools/ is upstream's LLVM 19.1.5 clang and ld.lld and a libxml2 stub the
  # linker asks for; the launcher finds them beside itself.
  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/sa2b $out/bin
    cp -r SA2BLauncher sa2b libSDL3.so.0 tools LICENSE.md THIRD_PARTY_NOTICES.txt README.txt \
      $out/share/sa2b/
    for b in sa2b SA2BLauncher; do
      cat >$out/bin/$b <<SH
    #!${stdenv.shell}
    export LD_LIBRARY_PATH=${lib.makeLibraryPath dlopened}\''${LD_LIBRARY_PATH:+:\$LD_LIBRARY_PATH}
    exec "\''${SA2B_DIR:-$out/share/sa2b}/$b" "\$@"
    SH
      chmod +x $out/bin/$b
    done
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Sonic Adventure 2: Battle (GameCube, USA) on aurora";
    homepage = "https://github.com/sonsegajp/Sonic-Adventure-2-Battle-Recompiled";
    # PolyForm Noncommercial 1.0.0 for the project's code.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "sa2b";
  };
})
