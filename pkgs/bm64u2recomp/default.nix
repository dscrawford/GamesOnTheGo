# BM64U2Recompiled (pommy-recomp) -- the N64Recomp/RT64 static recompilation
# of Bomberman 64: The Second Attack!.
#
# Upstream's prebuilt x86-64 Linux tarball patched onto nixpkgs' libraries, like
# pkgs/bm64recomp. It accepts only the US 2.0 ROM (one GameEntry, `bm64u2_us`);
# see src/client/env/games/n64/usa.bomberman_64_the_second_attack.nix.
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
  pname = "bm64u2recomp";
  version = "1.0.0";

  src = fetchurl {
    url =
      "https://github.com/bdragoncore/pommy-recomp/releases/download/"
      + "v${finalAttrs.version}/BM64U2Recompiled-v${finalAttrs.version}-Linux-X64.tar.gz";
    hash = "sha256-IdgTY+NbK1E0bcSjwfeDsaJcbNblsxEMZtmY+z+NAdc=";
  };

  sourceRoot = "BM64U2Recompiled";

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
    share=$out/share/bm64u2recomp
    mkdir -p $share
    cp -r BM64U2Recompiled assets recompcontrollerdb.txt $share/
    chmod +x $share/BM64U2Recompiled

    # assets/ is read from the working directory, and RT64 dlopens the
    # unversioned libvulkan.so, which autoPatchelf does not see.
    makeWrapper $share/BM64U2Recompiled $out/bin/BM64U2Recompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Bomberman 64: The Second Attack! on the N64Recomp/RT64 stack";
    homepage = "https://github.com/bdragoncore/pommy-recomp";
    # The port's code is GPL-3.0; the recompiled game code in the binary is not.
    license = lib.licenses.unfree; # ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "BM64U2Recompiled";
  };
})
