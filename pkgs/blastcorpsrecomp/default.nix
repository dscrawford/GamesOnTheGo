# Blast Corps: Recompiled -- the N64Recomp/RT64 static recompilation of Blast Corps.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/banjorecomp. It accepts only the USA v1.1 ROM (one GameEntry,
# `bc.n64.us`); see src/client/env/games/n64/usa.blast_corps_rev1.nix.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  unzip,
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
  pname = "blastcorpsrecomp";
  version = "1.1.1";

  # The release zip holds a tarball with no top-level directory.
  src = fetchurl {
    url =
      "https://github.com/SlaveOfIDO/blastcorps-recomp/releases/download/"
      + "${finalAttrs.version}/BlastCorpsRecompiled-${finalAttrs.version}-Linux-X64-Release.zip";
    hash = "sha256-/aQwiy6ibIjcNs1RV3/XiV5icOBPfl2aY18YCOSnAAg=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
    unzip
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

  unpackPhase = ''
    runHook preUnpack
    unzip -q $src
    tar xzf BlastCorpsRecompiled.tar.gz
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/blastcorpsrecomp
    cp -r BlastCorpsRecompiled assets recompcontrollerdb.txt $out/share/blastcorpsrecomp/
    chmod +x $out/share/blastcorpsrecomp/BlastCorpsRecompiled

    # assets/ is loaded relative to the working directory, and RT64 needs to be
    # told where the Vulkan loader is outside a NixOS session.
    makeWrapper $out/share/blastcorpsrecomp/BlastCorpsRecompiled $out/bin/BlastCorpsRecompiled \
      --chdir $out/share/blastcorpsrecomp \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Blast Corps on the N64Recomp/RT64 stack";
    homepage = "https://github.com/SlaveOfIDO/blastcorps-recomp";
    # GPL-3.0 port code, but the binary carries recompiled game code.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "BlastCorpsRecompiled";
  };
})
