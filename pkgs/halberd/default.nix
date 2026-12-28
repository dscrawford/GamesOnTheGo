# HALBERD -- Kirby 64: The Crystal Shards on the N64Recomp/RT64 stack.
#
# Upstream's prebuilt x86-64 Linux tarball patched onto nixpkgs' libraries,
# like pkgs/banjotooierecomp, with nixpkgs' SDL2 in place of the bundled one.
# Unlike the RecompFrontend ports it recompiles the game code from the ROM at
# start (N64Recomp's live recompiler) and takes the ROM, data folder and window
# mode on its command line; it accepts only the USA ROM (SHA-1 6cea2d46...). See
# src/client/env/games/n64/usa.kirby_64_the_crystal_shards.nix.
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
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "halberd";
  version = "0.3.7";

  src = fetchurl {
    url =
      "https://github.com/JR3DFUL/HALBERD/releases/download/"
      + "v${finalAttrs.version}/HALBERD-v${finalAttrs.version}-Linux-x64.tar.xz";
    hash = "sha256-QyBieo30OmgOXluJbtuUVs4Fh/yfI9TFVWEf3iR3n4A=";
  };

  sourceRoot = ".";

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
    libxkbcommon
    wayland
    alsa-lib
    pipewire
    libpulseaudio
    udev
    libx11
    libxext
    libxrandr
    libxi
    libxcursor
    libxfixes
  ];

  installPhase = ''
    runHook preInstall
    share=$out/share/halberd
    mkdir -p $share/lib
    # mods/, cheats/ and filters/ are read beside the binary.
    cp -r halberd-recomp cheats filters mods licenses COPYING $share/
    cp lib/librashader.so $share/lib/
    chmod +x $share/halberd-recomp

    # RT64 dlopens the unversioned libvulkan.so, which autoPatchelf does not
    # see; librashader.so is dlopened from lib/ too.
    makeWrapper $share/halberd-recomp $out/bin/halberd-recomp \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}:$share/lib
    runHook postInstall
  '';

  meta = {
    description = "Kirby 64: The Crystal Shards recompiled from the player's ROM on N64Recomp/RT64";
    homepage = "https://github.com/JR3DFUL/HALBERD";
    # The port's code is GPL-3.0; the game code it recompiles is not.
    license = lib.licenses.unfree; # ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "halberd-recomp";
  };
})
