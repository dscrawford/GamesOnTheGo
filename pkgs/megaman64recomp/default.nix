# Mega Man 64: Recompiled -- the N64Recomp/RT64 static recompilation of Mega Man 64.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/bm64recomp; the release zip holds a tarball. It accepts only the USA 1.0
# ROM (one GameEntry, `megaman.n64.us.1.0`); see
# src/client/env/games/n64/usa.mega_man_64.nix.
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
  pname = "megaman64recomp";
  version = "0.9.1";

  src = fetchurl {
    url =
      "https://github.com/MegaMan64Recomp/MegaMan64Recompiled/releases/download/"
      + "v${finalAttrs.version}/MegaMan64Recompiled-v${finalAttrs.version}-Linux-X64.zip";
    hash = "sha256-IxlF87WZrNSee7FprTiBx06rzALgFPYfMnSp5flVuiA=";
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
    tar xzf MegaMan64Recompiled.tar.gz -C src
    cd src
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    share=$out/share/megaman64recomp
    mkdir -p $share
    cp -r MegaMan64Recompiled assets recompcontrollerdb.txt $share/
    chmod +x $share/MegaMan64Recompiled

    # assets/ is read from the working directory, and RT64 dlopens the
    # unversioned libvulkan.so, which autoPatchelf does not see.
    makeWrapper $share/MegaMan64Recompiled $out/bin/MegaMan64Recompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Mega Man 64 on the N64Recomp/RT64 stack";
    homepage = "https://github.com/MegaMan64Recomp/MegaMan64Recompiled";
    license = lib.licenses.unfree; # recompiled game code; ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "MegaMan64Recompiled";
  };
})
