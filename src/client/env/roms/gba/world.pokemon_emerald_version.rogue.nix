# Pokémon Emerald Rogue EX-v2.1, compiled from source to the bare .gba. The
# launcher's `rogue` variant copies it into its state; the browser player gets
# it from nix/play-roms.nix. It needs no base ROM: the decomp carries its assets.
#
# Upstream publishes the game only as a UPS patch behind forum and Discord
# downloads, so the source is the one thing anything can pin. Three fixes, each
# found by hitting it:
#
#   * poryscript is not in nixpkgs and the Makefile hardcodes its path; it is a
#     static Go binary, fetched at the version init_deps.sh pins.
#   * mapjson vendors json11, which predates GCC 13 dropping the transitive
#     <cstdint>; its Makefile assigns CXXFLAGS with `:=`, so the flag goes on
#     the command line.
#   * Three sources `#include "string.h"` quoted, which scaninc reads as a
#     project file that does not exist, stopping make before anything links.
#
# libpng and zlib are named by store path: a loose search finds the ARM-cross
# zlib the toolchain drags in, which the host linker rejects as "incompatible".
{
  lib,
  stdenv,
  fetchFromGitHub,
  fetchurl,
  unzip,
  python3,
  pkg-config,
  libpng,
  zlib,
  pkgsCross,
}:
let
  version = "EX-v2.1";
  poryscript = fetchurl {
    url = "https://github.com/huderlem/poryscript/releases/download/3.0.2/poryscript-linux.zip";
    hash = "sha256-EIDCxIoBIvcuMyXgQZ6laJzNQL9L4/+iuxze6Zq/U+Y=";
  };
in
stdenv.mkDerivation {
  pname = "pokeemerald-rogue";
  inherit version;

  src = fetchFromGitHub {
    owner = "Pokabbie";
    repo = "pokeemerald-rogue";
    tag = version;
    hash = "sha256-3eb8GkCG427m6eYQ8DyFaI+R3sBxUeqIEFMbzhOn7pU=";
  };

  # Every arm-none-eabi binary is prefixed, so the cross linker never shadows the host one.
  nativeBuildInputs = [
    unzip
    python3
    pkg-config
    pkgsCross.arm-embedded.buildPackages.gcc
    pkgsCross.arm-embedded.buildPackages.binutils
  ];

  postPatch = ''
    patchShebangs .
    sed -i 's|#include "string\.h"|#include <string.h>|' \
      src/new_game.c src/rogue_multiplayer.c src/rogue_debug.c
    mkdir -p tools/poryscript
    unzip -q -o ${poryscript} -d tools/poryscript
    chmod +x tools/poryscript/poryscript-linux/poryscript
  '';

  env = {
    PKG_CONFIG_PATH = "${libpng.dev}/lib/pkgconfig";
    LIBRARY_PATH = lib.makeLibraryPath [
      libpng
      zlib
    ];
  };

  dontConfigure = true;
  enableParallelBuilding = true;

  buildPhase = ''
    runHook preBuild
    # The Makefile names /bin/bash, which a build sandbox has not got.
    make -C tools/mapjson SHELL="$SHELL" CXXFLAGS="-Wall -std=c++11 -O2 -include cstdint"
    make tools SHELL="$SHELL" -j"$NIX_BUILD_CORES"
    # RELEASE defaults to 0, a build with the developer menus on.
    make SHELL="$SHELL" RELEASE=1 -j"$NIX_BUILD_CORES"
    runHook postBuild
  '';

  installPhase = ''
    runHook preInstall
    install -Dm444 pokeemerald.gba $out
    runHook postInstall
  '';

  # A ROM, not a program: nothing to strip, patch or check for references.
  dontFixup = true;

}
