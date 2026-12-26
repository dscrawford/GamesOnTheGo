# Banjo: Recompiled -- the N64Recomp/RT64 static recompilation of Banjo-Kazooie.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/snowboardkids2recomp. It accepts only the USA 1.0 ROM (one GameEntry,
# `bk.n64.us.1.0`); see src/client/env/games/n64/usa.banjo_kazooie.nix.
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
  pname = "banjorecomp";
  version = "1.0.2";

  src = fetchurl {
    url =
      "https://github.com/BanjoRecomp/BanjoRecomp/releases/download/"
      + "v${finalAttrs.version}/BanjoRecompiled-v${finalAttrs.version}-Linux-X64.tar.gz";
    hash = "sha256-o0pNNhIhFx6mOOAWUwH/+BfFO5zUYWfFr/03hnz8etA=";
  };

  # No top-level directory in the tarball.
  sourceRoot = ".";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    SDL2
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
    mkdir -p $out/share/banjorecomp
    cp -r BanjoRecompiled assets recompcontrollerdb.txt $out/share/banjorecomp/
    chmod +x $out/share/banjorecomp/BanjoRecompiled

    # assets/ is loaded relative to the working directory, and RT64 needs to be
    # told where the Vulkan loader is outside a NixOS session.
    makeWrapper $out/share/banjorecomp/BanjoRecompiled $out/bin/BanjoRecompiled \
      --chdir $out/share/banjorecomp \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Banjo-Kazooie on the N64Recomp/RT64 stack";
    homepage = "https://github.com/BanjoRecomp/BanjoRecomp";
    license = lib.licenses.unfree; # recompiled game code; ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "BanjoRecompiled";
  };
})
