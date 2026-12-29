# Rayman 2: Recompiled -- n64hub's AI-written N64Recomp/RT64 static recompilation of
# Rayman 2: The Great Escape, packaged like pkgs/fzeroxrecomp. It accepts only the USA ROM (one
# GameEntry, `rayman2.n64.us.1.0`); see src/client/env/games/n64/usa.rayman_2_the_great_escape.nix.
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
  pname = "rayman2recomp";
  version = "0.1.23";

  src = fetchurl {
    url =
      "https://github.com/n64hub/rayman-2-recomp/releases/download/"
      + "v${finalAttrs.version}/Rayman2Recompiled-v${finalAttrs.version}-linux-x64.tar.gz";
    hash = "sha256-P1D+aoUzBN18FUDrJZJCFBCHvJwo6Q/ALnTubQzCgHQ=";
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
    share=$out/share/rayman2recomp
    mkdir -p $share
    cp -r Rayman2Recompiled assets recompcontrollerdb.txt recomplauncher.json LICENSE $share/
    chmod +x $share/Rayman2Recompiled

    # assets/ is read from the working directory; RT64 needs to be told where the Vulkan loader is.
    makeWrapper $share/Rayman2Recompiled $out/bin/Rayman2Recompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Rayman 2: The Great Escape on the N64Recomp/RT64 stack";
    homepage = "https://github.com/n64hub/rayman-2-recomp";
    license = lib.licenses.unfree; # GPL-3.0 port code, but the binary carries recompiled game code
    platforms = [ "x86_64-linux" ];
    mainProgram = "Rayman2Recompiled";
  };
})
