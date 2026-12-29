# Mario Golf: Recompiled -- n64hub's AI-written N64Recomp/RT64 static recompilation of
# Mario Golf, packaged like pkgs/fzeroxrecomp. It accepts only the USA ROM (one
# GameEntry, `mariogolf64.n64.us.1.0`); see src/client/env/games/n64/usa.mario_golf.nix.
# Its bundled SDL2 and libatomic give way to nixpkgs'.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  SDL2,
  vulkan-loader,
  libGL,
  libx11,
  libxext,
  libsm,
  libice,
  libxrandr,
  libxi,
  libxcursor,
  libxfixes,
  libxkbcommon,
  wayland,
  alsa-lib,
  pipewire,
  libpulseaudio,
  udev,
  gtk3,
  freetype,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "mariogolfrecomp";
  version = "0.1.81";

  src = fetchurl {
    url =
      "https://github.com/n64hub/mario-golf-recomp/releases/download/"
      + "v${finalAttrs.version}/MarioGolfRecompiled-v${finalAttrs.version}-linux-x64.tar.gz";
    hash = "sha256-qhI3olAj5riQ8R+5HDyXcnfmsr77ok/qJJP0noEYTp8=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    SDL2
    stdenv.cc.cc.lib
    vulkan-loader
    libGL
    gtk3
    freetype
    libxkbcommon
    wayland
    alsa-lib
    pipewire
    libpulseaudio
    udev
    libx11
    libxext
    libsm
    libice
    libxrandr
    libxi
    libxcursor
    libxfixes
  ];

  installPhase = ''
    runHook preInstall
    share=$out/share/mariogolfrecomp
    mkdir -p $share
    cp -r MarioGolfRecompiled assets recompcontrollerdb.txt recomplauncher.json LICENSE $share/
    chmod +x $share/MarioGolfRecompiled

    # assets/ is read from the working directory; RT64 needs to be told where the Vulkan loader is.
    makeWrapper $share/MarioGolfRecompiled $out/bin/MarioGolfRecompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Mario Golf on the N64Recomp/RT64 stack";
    homepage = "https://github.com/n64hub/mario-golf-recomp";
    license = lib.licenses.unfree; # GPL-3.0 port code, but the binary carries recompiled game code
    platforms = [ "x86_64-linux" ];
    mainProgram = "MarioGolfRecompiled";
  };
})
