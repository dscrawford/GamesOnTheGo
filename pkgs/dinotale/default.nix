# DinoTale -- the N64Recomp/RT64 static recompilation of Yoshi's Story.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/banjotooierecomp. It accepts only the USA (En,Ja) ROM; see
# src/client/env/games/n64/usa.yoshis_story.nix.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  SDL2,
  vulkan-loader,
  gtk3,
  freetype,
  libx11,
  zlib,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "dinotale";
  version = "0.1.11";

  src = fetchurl {
    url =
      "https://github.com/wootbeer/dinotale/releases/download/"
      + "${finalAttrs.version}/DinoTale-${finalAttrs.version}-linux.tar.gz";
    hash = "sha256-nhPuOPUPjh/IeHlOjsorrxM7DizM/rhT+WMF/cnEaik=";
  };

  nativeBuildInputs = [
    autoPatchelfHook
    makeWrapper
  ];

  buildInputs = [
    SDL2
    stdenv.cc.cc.lib
    vulkan-loader
    gtk3
    freetype
    libx11
    zlib
  ];

  installPhase = ''
    runHook preInstall
    share=$out/share/dinotale
    mkdir -p $share
    cp -r DinoTale assets licenses COPYING $share/
    chmod +x $share/DinoTale

    # No --chdir: with no assets/ in the working directory it moves to its
    # own folder by itself. RT64 dlopens the unversioned libvulkan.so, which
    # autoPatchelf does not see.
    makeWrapper $share/DinoTale $out/bin/DinoTale \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Yoshi's Story on the N64Recomp/RT64 stack";
    homepage = "https://github.com/wootbeer/dinotale";
    # The port's code is GPL-3.0; the recompiled game code in the binary is not.
    license = lib.licenses.unfree; # ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "DinoTale";
  };
})
