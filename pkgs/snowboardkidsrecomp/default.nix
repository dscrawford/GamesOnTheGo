# Snowboard Kids: Recompiled, the N64Recomp/RT64 static recompilation of the
# first game, by the author of pkgs/snowboardkids2recomp and packaged the same
# way: upstream's Linux x86-64 release, patched onto nixpkgs' libraries.
# It ships no game assets; the player's ROM is staged by
# src/client/env/games/n64/usa.snowboard_kids.nix.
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
  libxkbcommon,
  wayland,
  alsa-lib,
  pipewire,
  libpulseaudio,
  udev,
  # gtk3 is the launcher's file picker, freetype draws the RmlUi menus. Unlike
  # the sequel it links no curl: there is no mod browser to fetch.
  gtk3,
  freetype,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "snowboardkidsrecomp";
  version = "1.0.10";

  src = fetchurl {
    url =
      "https://github.com/cdlewis/snowboardkids-recomp/releases/download/"
      + "v${finalAttrs.version}/SnowboardKidsRecompiled-Linux-X64.tar.gz";
    hash = "sha256-ONPlJG7F6djw/LBvs+pn38FTXNgL9JGuOY/uxOW3LGA=";
  };

  # No top-level directory: the binary, assets/ and the controller database.
  sourceRoot = ".";

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    SDL2
    vulkan-loader
    libGL
    gtk3
    freetype
    stdenv.cc.cc.lib # libatomic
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
  ];

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/snowboardkidsrecomp
    cp -r SnowboardKidsRecompiled assets recompcontrollerdb.txt \
      $out/share/snowboardkidsrecomp/
    chmod +x $out/share/snowboardkidsrecomp/SnowboardKidsRecompiled

    # assets/ is read from the working directory, and RT64 dlopens the
    # Vulkan loader.
    makeWrapper $out/share/snowboardkidsrecomp/SnowboardKidsRecompiled \
      $out/bin/SnowboardKidsRecompiled \
      --chdir $out/share/snowboardkidsrecomp \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Snowboard Kids on the N64Recomp/RT64 stack";
    homepage = "https://github.com/cdlewis/snowboardkids-recomp";
    license = lib.licenses.unfree; # recompiled game code; ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "SnowboardKidsRecompiled";
  };
})
