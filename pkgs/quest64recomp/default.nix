# Quest64Tale Recompiled -- the N64Recomp/RT64 static recompilation of Quest 64.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/bmherorecomp. It accepts only the USA ROM (one GameEntry, `quest64_us`);
# see src/client/env/games/n64/usa.quest_64.nix.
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
  zlib,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "quest64recomp";
  version = "1.1.6";

  src = fetchurl {
    url =
      "https://github.com/boricuapab/quest64tale-recompiled/releases/download/"
      + "v${finalAttrs.version}/quest64tale-recompiled-linux_v${finalAttrs.version}.zip";
    hash = "sha256-EJt9ikbpy4JM8qKmO24buApi0V6nyz/nvQfidspz4EY=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
    unzip
  ];

  buildInputs = [
    SDL2
    stdenv.cc.cc.lib
    vulkan-loader
    libGL
    gtk3
    freetype
    zlib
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

  sourceRoot = "quest64tale-recompiled-linux_v${finalAttrs.version}";

  installPhase = ''
    runHook preInstall
    share=$out/share/quest64recomp
    mkdir -p $share
    cp -r Quest64Recompiled assets mods recompcontrollerdb.txt LICENSE $share/
    chmod +x $share/Quest64Recompiled

    # RT64 dlopens the unversioned libvulkan.so, which autoPatchelf does not see.
    makeWrapper $share/Quest64Recompiled $out/bin/Quest64Recompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Quest 64 on the N64Recomp/RT64 stack";
    homepage = "https://github.com/boricuapab/quest64tale-recompiled";
    # The port's code is GPL-3.0; the recompiled game code in the binary is not.
    license = lib.licenses.unfree; # ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "Quest64Recompiled";
  };
})
