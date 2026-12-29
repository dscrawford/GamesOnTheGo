# Conker's Bad Fur Day: Reloaded -- the N64Recomp/RT64 static recompilation of
# Conker's Bad Fur Day.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/hybridheavenrecomp. It accepts only the USA ROM (one GameEntry,
# `conker.n64.us.1.0`); see src/client/env/games/n64/usa.conkers_bad_fur_day.nix.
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
  pname = "conkerbfdreloaded";
  version = "1.4.12";

  src = fetchurl {
    url =
      "https://github.com/DahSidiAbdallah/ConkerBFDReloaded/releases/download/"
      + "v${finalAttrs.version}/ConkerBFDReloaded-v${finalAttrs.version}-Linux.tar.gz";
    hash = "sha256-074HhZ7uyfSNA/MCoYMK0NR9pJ7x5S3//C4WHCfB7yY=";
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
    share=$out/share/conkerbfdreloaded
    mkdir -p $share
    # The two DirectX shader compiler libraries are found through $ORIGIN.
    cp -r ConkerBFDReloaded libdxcompiler.so libdxil.so assets LICENSE $share/
    chmod +x $share/ConkerBFDReloaded

    # assets/ is read from the working directory (on Linux its "exe
    # directory" is the cwd), and RT64 dlopens the unversioned
    # libvulkan.so, which autoPatchelf does not see.
    makeWrapper $share/ConkerBFDReloaded $out/bin/ConkerBFDReloaded \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Conker's Bad Fur Day on the N64Recomp/RT64 stack";
    homepage = "https://github.com/DahSidiAbdallah/ConkerBFDReloaded";
    # The port's code is MIT; the recompiled game code in the binary is not.
    license = lib.licenses.unfree; # ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "ConkerBFDReloaded";
  };
})
