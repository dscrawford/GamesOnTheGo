# Wave Race 64: Recompiled on N64Recomp/RT64, packaged like
# pkgs/snap64recomp: upstream's Linux binary patched onto nixpkgs'.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  SDL2,
  vulkan-loader,
  libx11,
  zlib,
  freetype,
  # nativefiledialog's chooser; the launch hands over the ROM, so it never opens.
  gtk3,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "waverace64recomp";
  version = "1.0.2";

  src = fetchurl {
    url =
      "https://github.com/danielgomesvieira2000/wave-race-64-recomp/releases/download/"
      + "v${finalAttrs.version}/WaveRace64Recomp-${finalAttrs.version}-linux-x86_64.tar.gz";
    hash = "sha256-XqByBnMbGv3hD1KQlEOlC2S269ETY004OlU4+GQ35g8=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    SDL2
    gtk3
    zlib
    freetype
  ];

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/waverace64recomp
    cp -r WaveRace64Recomp assets LICENSE THIRD_PARTY_NOTICES.md licenses \
      $out/share/waverace64recomp/

    # RT64 loads the Vulkan loader at run time (volk), which autoPatchelf
    # cannot see.
    makeWrapper $out/share/waverace64recomp/WaveRace64Recomp $out/bin/WaveRace64Recomp \
      --chdir $out/share/waverace64recomp \
      --suffix LD_LIBRARY_PATH : ${
        lib.makeLibraryPath [
          vulkan-loader
          libx11
        ]
      }
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Wave Race 64 on the N64Recomp/RT64 stack";
    homepage = "https://github.com/danielgomesvieira2000/wave-race-64-recomp";
    license = lib.licenses.unfree; # recompiled game code; ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "WaveRace64Recomp";
  };
})
