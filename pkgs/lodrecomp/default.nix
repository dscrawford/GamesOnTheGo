# LodRecomp -- the N64Recomp/RT64 static recompilation of Castlevania: Legacy
# of Darkness (US only). An early work in progress upstream.
#
# Upstream's prebuilt x86-64 Linux binary patched onto nixpkgs' libraries, like
# pkgs/dinotale. See src/client/env/games/n64/usa.castlevania_legacy_of_darkness.nix.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  makeWrapper,
  SDL2,
  vulkan-loader,
  gtk3,
  pango,
  harfbuzz,
  atk,
  cairo,
  gdk-pixbuf,
  glib,
  freetype,
  zlib,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "lodrecomp";
  version = "0.2.29";

  src = fetchurl {
    url =
      "https://github.com/fliperama86/cvlod_recomp/releases/download/"
      + "v${finalAttrs.version}/LodRecomp-v${finalAttrs.version}-linux-x64.tar.gz";
    hash = "sha256-DZ5UOH76gvp0zqpYgxRZase6d2geMLkF3Yn+tfiUOq0=";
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
    pango
    harfbuzz
    atk
    cairo
    gdk-pixbuf
    glib
    freetype
    zlib
  ];

  installPhase = ''
    runHook preInstall
    share=$out/share/lodrecomp
    mkdir -p $share
    cp -r LodRecomp assets README.txt $share/
    chmod +x $share/LodRecomp

    # It finds assets/ beside its executable (SDL_GetBasePath). RT64 dlopens
    # the unversioned libvulkan.so, which autoPatchelf does not see.
    makeWrapper $share/LodRecomp $out/bin/LodRecomp \
      --suffix LD_LIBRARY_PATH : ${lib.makeLibraryPath [ vulkan-loader ]}
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Castlevania: Legacy of Darkness on the N64Recomp/RT64 stack";
    homepage = "https://github.com/fliperama86/cvlod_recomp";
    # The port's code is GPL-3.0; the recompiled game code in the binary is not.
    license = lib.licenses.unfree; # ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "LodRecomp";
  };
})
