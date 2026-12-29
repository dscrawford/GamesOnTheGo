# Goemon 64: Recompiled -- the N64Recomp/RT64 static recompilation of Mystical Ninja Starring Goemon.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/dk64recomp. It accepts only the USA ROM (one GameEntry, `mnsg.us`); see
# src/client/env/games/n64/usa.mystical_ninja_starring_goemon.nix.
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
  pname = "goemon64recomp";
  # Upstream tags every release -dev; this is its latest.
  version = "0.2.0-dev";

  # The release zip holds a tarball with no top-level directory.
  src = fetchurl {
    url =
      "https://github.com/klorfmorf/Goemon64Recomp/releases/download/"
      + "v${finalAttrs.version}/Goemon64Recompiled-Linux-X64-Release.zip";
    hash = "sha256-c+Deufq23rQDZXCMpMjvXvLQblQWCp6wiWVbBjs2Hw0=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
    unzip
  ];

  buildInputs = [
    stdenv.cc.cc.lib
    SDL2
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

  unpackPhase = ''
    runHook preUnpack
    unzip -q $src
    tar xzf Goemon64Recompiled.tar.gz
    runHook postUnpack
  '';

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/goemon64recomp
    cp -r Goemon64Recompiled assets recompcontrollerdb.txt $out/share/goemon64recomp/
    chmod +x $out/share/goemon64recomp/Goemon64Recompiled

    # assets/ is loaded relative to the working directory, and RT64 needs to be
    # told where the Vulkan loader is outside a NixOS session.
    makeWrapper $out/share/goemon64recomp/Goemon64Recompiled $out/bin/Goemon64Recompiled \
      --chdir $out/share/goemon64recomp \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Mystical Ninja Starring Goemon on the N64Recomp/RT64 stack";
    homepage = "https://github.com/klorfmorf/Goemon64Recomp";
    # GPL-3.0 port code, but the binary carries recompiled game code.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "Goemon64Recompiled";
  };
})
