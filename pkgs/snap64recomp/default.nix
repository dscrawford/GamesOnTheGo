# Snap64 Recomp: Pokémon Snap on N64Recomp/RT64, packaged like
# pkgs/snowboardkids2recomp: upstream's Linux binary patched onto nixpkgs'.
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
  # nativefiledialog's chooser; the launch hands over the ROM, so it never opens.
  gtk3,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "snap64recomp";
  version = "1.1.9";

  src = fetchurl {
    url =
      "https://github.com/JackandBeans/Snap64Recomp/releases/download/"
      + "v${finalAttrs.version}/Snap64Recomp-${finalAttrs.version}-linux-x86_64.tar.gz";
    hash = "sha256-Rtft0ZBltHo3XV+lGkCl3fprf8kch1BuDC7X/B2zd7E=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    SDL2
    gtk3
    zlib
  ];

  installPhase = ''
    runHook preInstall
    mkdir -p $out/share/snap64recomp
    cp -r Snap64Recomp gamecontrollerdb.txt menu_text cache LICENSE NOTICE.md licenses \
      $out/share/snap64recomp/

    # Its GPU check dlopens the unversioned libvulkan.so, and the Deck
    # detection libX11.so.6; neither is a DT_NEEDED autoPatchelf would see.
    makeWrapper $out/share/snap64recomp/Snap64Recomp $out/bin/Snap64Recomp \
      --chdir $out/share/snap64recomp \
      --suffix LD_LIBRARY_PATH : ${
        lib.makeLibraryPath [
          vulkan-loader
          libx11
        ]
      }
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Pokémon Snap on the N64Recomp/RT64 stack";
    homepage = "https://github.com/JackandBeans/Snap64Recomp";
    license = lib.licenses.unfree; # recompiled game code; ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "Snap64Recomp";
  };
})
