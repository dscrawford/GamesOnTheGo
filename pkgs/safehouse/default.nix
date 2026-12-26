# SafeHouse: native Sly Cooper 1-3 ports off the Sly decomps, upstream's Linux
# tarball patched onto nixpkgs like pkgs/melee-pc. Its SDL2 and FFmpeg need only
# libc, so they stay. The launcher is left out: it updates itself in place.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  libglvnd,
  vulkan-loader,
  libxkbcommon,
  wayland,
  libdecor,
  libx11,
  libxext,
  libxrandr,
  libxcursor,
  libxi,
  libxinerama,
  libxrender,
  libxxf86vm,
  libxfixes,
  libxscrnsaver,
  alsa-lib,
  libpulseaudio,
  pipewire,
  udev,
}:
let
  # dlopened by soname: GL by the games, the rest by SDL2.
  runtimeLibs = [
    libglvnd
    vulkan-loader
    libxkbcommon
    wayland
    libdecor
    libx11
    libxext
    libxrandr
    libxcursor
    libxi
    libxinerama
    libxrender
    libxxf86vm
    libxfixes
    libxscrnsaver
    alsa-lib
    libpulseaudio
    pipewire
    udev
  ];
in
stdenv.mkDerivation (finalAttrs: {
  pname = "safehouse";
  version = "0.5.469";

  src = fetchurl {
    url =
      "https://github.com/FridiNaTor1/SafeHouse/releases/download/"
      + "v${finalAttrs.version}/SafeHouse-Launcher-Linux-x86_64.tar.gz";
    hash = "sha256-lu6I23DBbFlLVcqt2yK1bORjsMUxm/ftieUj1ZoLTDY=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];
  buildInputs = [ stdenv.cc.cc.lib ];

  dontConfigure = true;
  dontBuild = true;

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/safehouse $out/bin
    cp -r bin lib share/safehouse/steam $out/share/safehouse/
    for game in Sly1 Sly2 Sly3; do
      makeWrapper $out/share/safehouse/bin/$game-Release $out/bin/$game \
        --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath runtimeLibs}
    done
    ln -s $out/share/safehouse/bin/cane-extractor $out/bin/cane-extractor
    runHook postInstall
  '';

  meta = {
    description = "Native PC ports of Sly Cooper 1, 2 and 3";
    homepage = "https://github.com/FridiNaTor1/SafeHouse";
    # No licence is published, and the decompiled game code cannot be licensed.
    license = lib.licenses.unfree;
    platforms = [ "x86_64-linux" ];
    mainProgram = "Sly2";
  };
})
