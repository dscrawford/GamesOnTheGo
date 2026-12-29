# Excitebike 64: Recompiled -- n64hub's AI-written N64Recomp/RT64 static recompilation of
# Excitebike 64, packaged like pkgs/fzeroxrecomp. It accepts only the USA Rev 1 ROM (one
# GameEntry, `excitebike64.n64.us.1.1`); see src/client/env/games/n64/usa.excitebike_64_rev1.nix.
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
  pname = "excitebike64recomp";
  version = "0.1.35";

  src = fetchurl {
    url =
      "https://github.com/n64hub/excitebike-64-recomp/releases/download/"
      + "v${finalAttrs.version}/Excitebike64Recompiled-v${finalAttrs.version}-linux-x64.tar.gz";
    hash = "sha256-YeHqaSfnz1QkXxifhW2y5ZtkUagHujIi0fB3QjPYl3I=";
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
    share=$out/share/excitebike64recomp
    mkdir -p $share
    cp -r Excitebike64Recompiled assets recompcontrollerdb.txt recomplauncher.json LICENSE $share/
    chmod +x $share/Excitebike64Recompiled

    # assets/ is read from the working directory; RT64 needs to be told where the Vulkan loader is.
    makeWrapper $share/Excitebike64Recompiled $out/bin/Excitebike64Recompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Excitebike 64 on the N64Recomp/RT64 stack";
    homepage = "https://github.com/n64hub/excitebike-64-recomp";
    license = lib.licenses.unfree; # GPL-3.0 port code, but the binary carries recompiled game code
    platforms = [ "x86_64-linux" ];
    mainProgram = "Excitebike64Recompiled";
  };
})
