# BM64Recompiled -- the N64Recomp/RT64 static recompilation of Bomberman 64.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/banjorecomp; the release zip holds a tarball. It accepts only the USA
# ROM (one GameEntry, `bm64_us`); see src/client/env/games/n64/usa.bomberman_64.nix.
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
  pname = "bm64recomp";
  version = "1.0.0";

  src = fetchurl {
    url =
      "https://github.com/RevoSucks/BM64Recomp/releases/download/"
      + "v${finalAttrs.version}/BM64Recompiled-Linux-X64-Release.zip";
    hash = "sha256-Co8YiSlcoOBoAuNzF4YuFVLpjwkCLBEbFFOW82riC7o=";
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
    tar xzf BM64Recompiled.tar.gz -C src
    cd src
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    share=$out/share/bm64recomp
    mkdir -p $share
    cp -r BM64Recompiled assets recompcontrollerdb.txt $share/
    chmod +x $share/BM64Recompiled

    # assets/ is read from the working directory, and RT64 dlopens the
    # unversioned libvulkan.so, which autoPatchelf does not see.
    makeWrapper $share/BM64Recompiled $out/bin/BM64Recompiled \
      --chdir $share \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Bomberman 64 on the N64Recomp/RT64 stack";
    homepage = "https://github.com/RevoSucks/BM64Recomp";
    license = lib.licenses.unfree; # recompiled game code; ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "BM64Recompiled";
  };
})
