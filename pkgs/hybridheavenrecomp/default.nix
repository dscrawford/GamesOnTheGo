# Hybrid Heaven: Recompiled -- the N64Recomp/RT64 static recompilation of Hybrid Heaven.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/megaman64recomp. It accepts only the retail USA ROM (one GameEntry,
# `hybridheaven.us`); see src/client/env/games/n64/usa.hybrid_heaven.nix.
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
  pname = "hybridheavenrecomp";
  version = "1.0.1";

  src = fetchurl {
    url =
      "https://github.com/ogdanimal/HybridHeaven-Recomp/releases/download/"
      + "v${finalAttrs.version}/HybridHeaven-${finalAttrs.version}-linux-x86_64.tar.gz";
    hash = "sha256-BJVQ9E5C6sj03cA7gY0qZYHVUoOyvUQFXzEumjbOduE=";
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
    share=$out/share/hybridheavenrecomp
    mkdir -p $share
    cp -r HybridHeavenRecompiled assets recompcontrollerdb.txt $share/
    chmod +x $share/HybridHeavenRecompiled

    # assets/ is read from the working directory, and RT64 dlopens the
    # unversioned libvulkan.so, which autoPatchelf does not see.
    makeWrapper $share/HybridHeavenRecompiled $out/bin/HybridHeavenRecompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Hybrid Heaven on the N64Recomp/RT64 stack";
    homepage = "https://github.com/ogdanimal/HybridHeaven-Recomp";
    # The port's code is GPL-3.0; the recompiled game code in the binary is not.
    license = lib.licenses.unfree; # ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "HybridHeavenRecompiled";
  };
})
