# BMHeroRecompiled -- the N64Recomp/RT64 static recompilation of Bomberman Hero.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/bm64recomp; the release zip holds a tarball. It accepts only the USA
# ROM (one GameEntry, `bmhero`); see src/client/env/games/n64/usa.bomberman_hero.nix.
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
  pname = "bmherorecomp";
  version = "0.7.1";

  src = fetchurl {
    url =
      "https://github.com/RevoSucks/BMHeroRecomp/releases/download/"
      + "v${finalAttrs.version}/BMHeroRecompiled-Linux-X64-Release.zip";
    hash = "sha256-jM+ZUwevnDXv3JnSQEApyFiNpcMU9a53H+2I0twKVow=";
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
    mkdir src
    tar xzf BMHeroRecompiled.tar.gz -C src
    cd src
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    share=$out/share/bmherorecomp
    mkdir -p $share
    cp -r BMHeroRecompiled assets recompcontrollerdb.txt $share/
    chmod +x $share/BMHeroRecompiled

    # assets/ is read from the working directory, and RT64 dlopens the
    # unversioned libvulkan.so, which autoPatchelf does not see.
    makeWrapper $share/BMHeroRecompiled $out/bin/BMHeroRecompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Bomberman Hero on the N64Recomp/RT64 stack";
    homepage = "https://github.com/RevoSucks/BMHeroRecomp";
    # The port's code is GPL-3.0; the recompiled game code in the binary is not.
    license = lib.licenses.unfree; # ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "BMHeroRecompiled";
  };
})
