# SotE-Recomp -- the N64Recomp/RT64 static recompilation of Star Wars:
# Shadows of the Empire.
#
# Upstream's prebuilt x86-64 Linux tarball patched onto nixpkgs' libraries.
# Only its own libsandec.so (the SAN movie decoder) is kept from the bundled
# lib/. It accepts only the USA Rev 2 (v1.2) ROM; see
# src/client/env/games/n64/usa.star_wars_shadows_of_the_empire_rev2.nix.
{
  lib,
  stdenv,
  fetchurl,
  autoPatchelfHook,
  SDL2,
  dbus,
  vulkan-loader,
}:
stdenv.mkDerivation (finalAttrs: {
  pname = "soterecomp";
  version = "0.9.11";

  src = fetchurl {
    url =
      "https://github.com/GTTeancum/SotE-Recomp/releases/download/"
      + "${finalAttrs.version}/SotE-Recomp-${finalAttrs.version}-linux-x86_64.tar.gz";
    hash = "sha256-mA2y4ZDI26Y4ZnVZcJrXq+5aSV/31nngv+pcj0OvRvA=";
  };

  sourceRoot = "SotE-Recomp-${finalAttrs.version}-linux-x86_64";

  nativeBuildInputs = [ autoPatchelfHook ];

  buildInputs = [
    SDL2
    dbus
    stdenv.cc.cc.lib
  ];

  # RT64 dlopens the unversioned libvulkan.so, which autoPatchelf does not see.
  runtimeDependencies = [ vulkan-loader ];

  installPhase = ''
    runHook preInstall
    share=$out/share/soterecomp
    mkdir -p $share/lib
    cp -r sote_recomp CONTROLS_MODERN.INI Sdata textures LICENSE LICENSES.md licenses $share/
    cp lib/libsandec.so $share/lib/
    chmod +x $share/sote_recomp
    runHook postInstall
  '';

  meta = {
    description = "Static recompilation of Star Wars: Shadows of the Empire on the N64Recomp/RT64 stack";
    homepage = "https://github.com/GTTeancum/SotE-Recomp";
    # The port's code is MIT; the recompiled game code in the binary is not.
    license = lib.licenses.unfree; # ROM supplied by the player
    platforms = [ "x86_64-linux" ];
    mainProgram = "sote_recomp";
  };
})
